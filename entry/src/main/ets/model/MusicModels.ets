/**
 * Core domain models and MyGo Music compatible MusicSource contract.
 * Strict ArkTS compliant (no any/unknown, explicit interfaces and classes).
 */

export type SearchKind = 'tracks' | 'albums' | 'artists' | 'playlists' | 'shows';
export type AudioQuality = 'standard' | 'high' | 'lossless';
export type PlaybackMode = 'stream' | 'remote';
export type AppearanceMode = 'system' | 'light' | 'dark';
export type PlayerStyle = 'cover' | 'vinyl' | 'cassette';
export type StageStyle = 'flow' | 'steps' | 'tilt';
export type HeaderKind = 'image' | 'audio';
export type PluginSettingType = 'text' | 'password' | 'boolean' | 'select';
export type MusicErrorCode =
  'signIn' | 'setup' | 'unavailable' | 'unsupported' | 'network' | 'timeout' | 'unknown';

export enum RepeatMode {
  Off = 0,
  All = 1,
  One = 2
}

export class MusicError extends Error {
  code: MusicErrorCode;

  constructor(code: MusicErrorCode, message: string) {
    super(message);
    this.code = code;
    this.name = 'MusicError';
  }
}

export interface Artist {
  id: string;
  name: string;
  imageUrl?: string;
  following?: boolean;
}

export interface Album {
  id: string;
  name: string;
  imageUrl?: string;
  artists?: Artist[];
  released?: string;
  saved?: boolean;
}

export interface Track {
  id: string;
  source: string;
  name: string;
  artists: Artist[];
  album: Album;
  duration: number; // milliseconds
  url?: string;
  unavailable?: boolean;
  // Podcast episode fields
  showId?: string;
  description?: string;
  published?: string;
}

export interface Playlist {
  id: string;
  name: string;
  imageUrl?: string;
  description?: string;
  owner?: string;
  trackCount?: number;
  mine?: boolean;
  saved?: boolean;
  fixed?: boolean;
  tracks?: Track[];
}

export interface AlbumPage {
  album: Album;
  tracks: Track[];
}

export interface ArtistPage {
  artist: Artist;
  tracks: Track[];
  albums: Album[];
}

export interface Account {
  id: string;
  name: string;
  imageUrl?: string;
  page?: string;
}

export interface SearchResult {
  tracks: Track[];
  albums: Album[];
  artists: Artist[];
  playlists: Playlist[];
  shows: Show[];
  more: boolean;
}

export interface TrackPage {
  tracks: Track[];
  more: boolean;
}

export interface AlbumListPage {
  albums: Album[];
  more: boolean;
}

export interface Show {
  id: string;
  name: string;
  imageUrl?: string;
  description?: string;
  publisher?: string;
  publisherPage?: string;
  episodeCount?: number;
  subscribed?: boolean;
}

export interface ShowPage {
  show: Show;
  episodes: Track[];
  more: boolean;
}

export interface Station {
  id: string;
  name: string;
  description?: string;
  imageUrl?: string;
}

export interface Comment {
  id: string;
  author: string;
  avatarUrl?: string;
  text: string;
  time: number; // epoch ms
  likes: number;
  liked: boolean;
}

export interface CommentPage {
  comments: Comment[];
  total: number;
  more: boolean;
}

export interface BrowseLink {
  title: string;
  subtitle?: string;
  imageUrl?: string;
  page: string;
}

export interface Section {
  title?: string;
  tracks?: Track[];
  albums?: Album[];
  artists?: Artist[];
  playlists?: Playlist[];
  shows?: Show[];
  stations?: Station[];
  links?: BrowseLink[];
  morePage?: string;
  empty?: string;
  pageTitle?: string;
  subtitle?: string;
}

export interface Browse {
  title?: string;
  subtitle?: string;
  imageUrl?: string;
  description?: string;
  sections: Section[];
}

export interface NavItem {
  title?: string;
  page?: string;
  builtin?: string; // 'home' | 'liked' | 'savedAlbums' | 'stations' | 'shows'
  icon?: string;
}

export interface StreamInfo {
  url: string;
  type: string; // 'mp3' | 'flac' | 'ogg' | 'wav' | 'm4a' | 'mp4' | 'aac' | 'opus'
  quality?: string;
  bitRate?: number;
  size?: number;
  peak?: number;
  gain?: number;
  headers?: Record<string, string>;
  codec?: string;
  label?: string;
}

export interface QualityBadgeInfo {
  label: string;
  isLossless: boolean;
  isHiRes: boolean;
  isSpatial: boolean;
  isAudioVivid: boolean;
}

function normalizeBitRateKbps(bitRate: number): number {
  if (!Number.isFinite(bitRate) || bitRate <= 0) {
    return 0;
  }
  return bitRate > 10000 ? Math.round(bitRate / 1000) : Math.round(bitRate);
}

export function isHighTierQualityToken(raw: string): boolean {
  const q = raw.trim().toLowerCase();
  return q === 'lossless' || q === 'sq' || q === 'flac' ||
    q === 'hires' || q === 'hi-res' || q === 'hi_res' || q === 'hr' ||
    q === 'flac24bit' || q === 'master' || q === 'jymaster' ||
    q === 'spatial' || q === 'vivid' || q === 'audio_vivid' || q === 'audiovivid' ||
    q === 'atmos' || q === 'dolby' || q === 'jyeffect' || q === 'sky' || q === 'surround';
}

export function resolveQualityBadge(
  quality: string,
  streamType: string,
  bitRate: number,
  codec: string = '',
  explicitLabel: string = ''
): QualityBadgeInfo {
  const q = quality.trim().toLowerCase();
  const t = streamType.trim().toLowerCase();
  const c = codec.trim().toLowerCase();
  const kbps = normalizeBitRateKbps(bitRate);
  const custom = explicitLabel.trim().toUpperCase().substring(0, 16);

  const isAudioVivid =
    c.indexOf('av3a') >= 0 || c.indexOf('vivid') >= 0 ||
    q === 'vivid' || q === 'audio_vivid' || q === 'audiovivid' ||
    custom === 'AUDIO VIVID';
  const isSpatial =
    isAudioVivid ||
    q === 'spatial' || q === 'atmos' || q === 'dolby' || q === 'jyeffect' || q === 'sky' || q === 'surround' ||
    c.indexOf('atmos') >= 0 || c.indexOf('eac3') >= 0 || c.indexOf('ac-4') >= 0 || c.indexOf('ac4') >= 0 ||
    custom === 'SPATIAL' || custom === 'DOLBY ATMOS';
  const isMaster = q === 'master' || q === 'jymaster' || custom === 'MASTER';
  const isHiRes =
    isMaster ||
    q === 'hires' || q === 'hi-res' || q === 'hi_res' || q === 'hr' || q === 'flac24bit' ||
    custom === 'HI-RES';
  const isLosslessBase =
    isSpatial || isHiRes ||
    q === 'lossless' || q === 'sq' ||
    t === 'flac' || t === 'wav';

  if (custom.length > 0) {
    return {
      label: custom,
      isLossless: isLosslessBase,
      isHiRes: isHiRes,
      isSpatial: isSpatial,
      isAudioVivid: isAudioVivid
    };
  }
  if (isAudioVivid) {
    return {
      label: 'AUDIO VIVID',
      isLossless: true,
      isHiRes: false,
      isSpatial: true,
      isAudioVivid: true
    };
  }
  if (isSpatial) {
    return {
      label: q === 'dolby' || q === 'atmos' ? 'DOLBY' : 'SPATIAL',
      isLossless: true,
      isHiRes: false,
      isSpatial: true,
      isAudioVivid: false
    };
  }
  if (isMaster) {
    return {
      label: 'MASTER',
      isLossless: true,
      isHiRes: true,
      isSpatial: false,
      isAudioVivid: false
    };
  }
  if (isHiRes || (isLosslessBase && kbps >= 1200)) {
    return {
      label: 'HI-RES',
      isLossless: true,
      isHiRes: true,
      isSpatial: false,
      isAudioVivid: false
    };
  }
  if (isLosslessBase) {
    return {
      label: 'LOSSLESS',
      isLossless: true,
      isHiRes: false,
      isSpatial: false,
      isAudioVivid: false
    };
  }
  if (q === 'high' || q === 'hq' || q === 'exhigh' || q === '320k') {
    return {
      label: 'HQ',
      isLossless: false,
      isHiRes: false,
      isSpatial: false,
      isAudioVivid: false
    };
  }
  if (q === 'standard' || q === 'pq' || q === '128k') {
    return {
      label: 'STANDARD',
      isLossless: false,
      isHiRes: false,
      isSpatial: false,
      isAudioVivid: false
    };
  }
  return {
    label: q.length > 0 ? q.toUpperCase().substring(0, 16) : '',
    isLossless: false,
    isHiRes: false,
    isSpatial: false,
    isAudioVivid: false
  };
}

export interface LyricWordData {
  start: number; // ms
  end: number;   // ms
  text: string;
}

export interface LyricLineData {
  start: number; // ms
  end?: number;  // ms
  text?: string;
  translation?: string;
  words?: LyricWordData[];
}

export interface LyricsData {
  lrc?: string;
  translation?: string;
  lines?: LyricLineData[];
}

export interface ParsedLyricWord {
  text: string;
  startMs: number;
  endMs: number;
}

export interface ParsedLyricLine {
  atMs: number;
  endMs: number;
  text: string;
  translation: string;
  words: ParsedLyricWord[];
}

export interface QuietSpan {
  fromMs: number;
  toMs: number;
}

export interface ParsedLyrics {
  lines: ParsedLyricLine[];
  quiets: QuietSpan[];
  lang: string; // 'ja' | ''
}

export interface RemoteDevice {
  id: string;
  name: string;
  active: boolean;
}

export interface RemoteState {
  playing: boolean;
  trackId: string;
  position: number; // ms
  duration: number; // ms
  volume: number;   // 0..100
  device: string;
}

export interface PluginSettingOption {
  value: string;
  label: string;
}

export interface PluginSettingDef {
  key: string;
  label: string;
  help?: string;
  link?: string;
  type: PluginSettingType;
  options?: PluginSettingOption[];
}

export interface PluginPermissions {
  network: string[];
  process: string[];
}

export interface RequestHeaderRule {
  hosts: string[];
  kinds: HeaderKind[];
  headers: Record<string, string>;
}

export interface PluginManifest {
  id: string;
  name: string;
  version: string;
  minAppVersion: string;
  main: string;
  icon: string;
  playback: PlaybackMode;
  permissions: PluginPermissions;
  requestHeaders: RequestHeaderRule[];
  settings: PluginSettingDef[];
  navigation: NavItem[];
}

export interface PluginOrigin {
  repo: string;
  version: string;
}

export interface CommunityPlugin {
  repo: string;
  name: string;
  shortName: string;
  description: string;
  stars: number;
  updatedAt: string;
  avatarUrl: string;
  homepage: string;
  htmlUrl: string;
}

export interface PendingPluginInstall {
  stagingDir: string;
  pluginRoot: string;
  manifest: PluginManifest;
  repo: string;
  version: string;
  isUpdate: boolean;
  asksMorePermissions: boolean;
  newNetworkHosts: string[];
  newProcessPrograms: string[];
}

export interface SignInPrompt {
  qr?: string;
  text?: string;
}

export interface WebSignInOptions {
  url: string;
  cookiesOf: string;
  until: string[];
  userAgent?: string;
  redirectPrefix?: string;
}

export interface RedirectOptions {
  port: number;
  path?: string;
  timeout?: number;
  page?: string;
}

export interface SourceInfo {
  id: string;
  name: string;
  version: string;
  iconPath: string;
  playback: PlaybackMode;
  settings: PluginSettingDef[];
  navigation: NavItem[];
  permissions: PluginPermissions;
  enabled: boolean;
  isLocal: boolean;
  repo: string;
  installedVersion: string;
  updateVersion: string;
}

export interface SourceCapabilities {
  signIn: boolean;
  signOut: boolean;
  account: boolean;
  search: boolean;
  suggest: boolean;
  playlists: boolean;
  playlist: boolean;
  album: boolean;
  artist: boolean;
  liked: boolean;
  recent: boolean;
  home: boolean;
  browse: boolean;
  isLiked: boolean;
  like: boolean;
  likeEpisode: boolean;
  createPlaylist: boolean;
  renamePlaylist: boolean;
  deletePlaylist: boolean;
  addToPlaylist: boolean;
  removeFromPlaylist: boolean;
  movePlaylistTrack: boolean;
  savePlaylist: boolean;
  followArtist: boolean;
  saveAlbum: boolean;
  savedAlbums: boolean;
  shows: boolean;
  show: boolean;
  subscribeShow: boolean;
  stations: boolean;
  stationNext: boolean;
  comments: boolean;
  likeComment: boolean;
  postComment: boolean;
  lyrics: boolean;
  stream: boolean;
  remotePlay: boolean;
}

export interface AppSettings {
  language: string; // 'system' | 'zh-CN' | 'en'
  activeSourceId: string;
  disabledPlugins: string[];
  quality: AudioQuality;
  appearance: AppearanceMode;
  playerStyle: PlayerStyle;
  stageStyle: StageStyle;
  volume: number; // 0..1
  normalize: boolean;
  hotComments: boolean;
  reduceMotion: boolean;
  cacheMB: number; // 0 | 512 | 1024 | 2048 | 5120
  searchHistory: string[];
  pluginsCheckedAt: number;
  pluginUpdates: Record<string, string>;
  remoteBridgeUrl: string;
  remoteBridgeToken: string;
}

export interface PlaybackSession {
  queue: Track[];
  order: number[];
  at: number;
  shuffle: boolean;
  repeat: RepeatMode;
  positionMs: number;
  radio: string;
}

export interface MusicSource {
  readonly id: string;
  info(): SourceInfo;
  can(method: string): boolean;
  capabilities(): SourceCapabilities;
  headersFor(url: string, kind: HeaderKind): Record<string, string> | null;
  getSetting(key: string): string;
  setSetting(key: string, value: string): Promise<void>;

  // Auth
  signIn(): Promise<Account>;
  signOut(): Promise<void>;
  account(): Promise<Account | null>;

  // Browse & Search
  home(): Promise<Browse>;
  browse(page: string): Promise<Browse>;
  search(query: string, kind: SearchKind, offset: number): Promise<SearchResult>;
  suggest(query: string): Promise<string[]>;
  recent(): Promise<Track[]>;
  played(trackId: string): Promise<void>;

  // Likes & Library
  liked(offset: number): Promise<TrackPage>;
  isLiked(ids: string[]): Promise<Record<string, boolean>>;
  like(id: string, on: boolean): Promise<void>;
  likeEpisode(id: string, on: boolean): Promise<void>;
  album(id: string): Promise<AlbumPage>;
  artist(id: string): Promise<ArtistPage>;
  saveAlbum(id: string, on: boolean): Promise<void>;
  savedAlbums(offset: number): Promise<AlbumListPage>;
  followArtist(id: string, on: boolean): Promise<void>;

  // Playlists
  playlists(): Promise<Playlist[]>;
  playlist(id: string): Promise<Playlist>;
  createPlaylist(name: string): Promise<Playlist>;
  renamePlaylist(id: string, name: string): Promise<void>;
  deletePlaylist(id: string): Promise<void>;
  addToPlaylist(id: string, trackIds: string[]): Promise<void>;
  removeFromPlaylist(id: string, trackIds: string[]): Promise<void>;
  movePlaylistTrack(id: string, from: number, to: number): Promise<void>;
  savePlaylist(id: string, on: boolean): Promise<void>;

  // Podcasts
  shows(): Promise<Show[]>;
  show(id: string, offset: number): Promise<ShowPage>;
  subscribeShow(id: string, on: boolean): Promise<void>;

  // Radio / Stations
  stations(): Promise<Station[]>;
  stationNext(id: string): Promise<Track[]>;

  // Comments
  comments(trackId: string, offset: number): Promise<CommentPage>;
  likeComment(trackId: string, commentId: string, on: boolean): Promise<void>;
  postComment(trackId: string, text: string): Promise<Comment>;

  // Playback & Lyrics
  lyrics(id: string): Promise<LyricsData>;
  stream(id: string, quality: AudioQuality): Promise<StreamInfo>;

  // Remote Playback
  remotePlay(ids: string[], start: number, positionMs: number): Promise<void>;
  remotePause(): Promise<void>;
  remoteResume(): Promise<void>;
  remoteSeek(positionMs: number): Promise<void>;
  remoteVolume(percent: number): Promise<void>;
  remoteState(): Promise<RemoteState | null>;
  remoteDevices(): Promise<RemoteDevice[]>;
  remoteUse(deviceId: string): Promise<void>;

  close(): void;
}

export function createEmptyCapabilities(): SourceCapabilities {
  return {
    signIn: false,
    signOut: false,
    account: false,
    search: false,
    suggest: false,
    playlists: false,
    playlist: false,
    album: false,
    artist: false,
    liked: false,
    recent: false,
    home: false,
    browse: false,
    isLiked: false,
    like: false,
    likeEpisode: false,
    createPlaylist: false,
    renamePlaylist: false,
    deletePlaylist: false,
    addToPlaylist: false,
    removeFromPlaylist: false,
    movePlaylistTrack: false,
    savePlaylist: false,
    followArtist: false,
    saveAlbum: false,
    savedAlbums: false,
    shows: false,
    show: false,
    subscribeShow: false,
    stations: false,
    stationNext: false,
    comments: false,
    likeComment: false,
    postComment: false,
    lyrics: false,
    stream: false,
    remotePlay: false
  };
}

export function createDefaultSettings(): AppSettings {
  return {
    language: 'system',
    activeSourceId: 'demo',
    disabledPlugins: [],
    quality: 'high',
    appearance: 'system',
    playerStyle: 'cover',
    stageStyle: 'flow',
    volume: 0.85,
    normalize: true,
    hotComments: true,
    reduceMotion: false,
    cacheMB: 2048,
    searchHistory: [],
    pluginsCheckedAt: 0,
    pluginUpdates: {},
    remoteBridgeUrl: '',
    remoteBridgeToken: ''
  };
}

export function artistsDisplay(artists: Artist[] | undefined): string {
  if (!artists || artists.length === 0) {
    return '';
  }
  const names: string[] = [];
  for (let i = 0; i < artists.length; i++) {
    const artist = artists[i];
    if (!artist) {
      continue;
    }
    const trimmed = typeof artist.name === 'string' ? artist.name.trim() : '';
    if (trimmed.length > 0) {
      names.push(trimmed);
    }
  }
  return names.join(' / ');
}

export function formatDurationMs(ms: number): string {
  if (!Number.isFinite(ms) || ms <= 0) {
    return '0:00';
  }
  const totalSec = Math.floor(ms / 1000);
  const hours = Math.floor(totalSec / 3600);
  const minutes = Math.floor((totalSec % 3600) / 60);
  const seconds = totalSec % 60;
  const secStr = seconds < 10 ? `0${seconds}` : `${seconds}`;
  if (hours > 0) {
    const minStr = minutes < 10 ? `0${minutes}` : `${minutes}`;
    return `${hours}:${minStr}:${secStr}`;
  }
  return `${minutes}:${secStr}`;
}

export function sizedImageUrl(url: string | undefined, size: number = 600): string {
  if (!url || url.length === 0) {
    return '';
  }
  const target = Number.isFinite(size) && size >= 1 ? `${Math.round(size)}` : '600';
  return url
    .replace(/\{size\}/g, target)
    .replace(/%7[bB]size%7[dD]/g, target);
}
