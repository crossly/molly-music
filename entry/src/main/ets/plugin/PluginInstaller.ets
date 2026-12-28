/**
 * Community plugin discovery, GitHub release downloader, ZIP extractor,
 * manifest/syntax validator, permission diff detector, and atomic installer.
 * Strict ArkTS compliant.
 */

import { http } from '@kit.NetworkKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { zlib } from '@kit.BasicServicesKit';
import jsvm from 'libmolly_jsvm.so';
import {
  CommunityPlugin,
  PendingPluginInstall,
  PluginOrigin
} from '../model/MusicModels';
import { CommunitySearchPage } from '../store/AppStoreContract';
import { stringToUtf8Bytes, utf8BytesToString } from './CryptoUtil';
import {
  analyzeProcessCompatibility,
  parseManifest,
  parseRawProcessPermissions
} from './PluginManifest';
import { PluginSource } from './PluginSource';
import { wrapPluginModule } from './PluginTranspiler';
import { formatErrorMessage } from './PluginWorkerHelpers';
import { patternCoveredByNetwork } from './RequestHeadersEngine';

const GITHUB_USER_AGENT = 'MollyMusic-HarmonyOS/1.0';
const GITHUB_API_ACCEPT = 'application/vnd.github+json';
const SEARCH_PER_PAGE = 30;
const SEARCH_CACHE_TTL_MS = 60 * 60 * 1000; // 1 hour
const SEARCH_CACHE_MAX = 50;
const MAX_ZIP_BYTES = 50 * 1024 * 1024;     // 50 MB
const MAX_ZIP_CD_BYTES = 16 * 1024 * 1024;  // 16 MB central directory guard
const MAX_ZIP_ENTRIES = 2000;
const MAX_EXTRACTED_BYTES = 150 * 1024 * 1024; // 150 MB zip-bomb guard

const PLATFORM_MARKERS: string[] = [
  'darwin', 'macos', 'osx', 'mac-', '-mac', '_mac', 'mac_',
  'win32', 'win64', 'windows', '-win', '_win', 'win_',
  'linux', 'amd64', 'x86_64', 'x64', '-x86', '_x86',
  'arm64', 'aarch64', 'armv7', 'armhf', 'i386', 'i686', '386'
];

interface EvalScriptResult {
  ok?: boolean;
  value?: string;
  error?: string;
}

export interface LatestReleaseInfo {
  version: string;
  downloadUrl: string;
}

export interface StagedSwapResult {
  installedDir: string;
  backupDir: string;
}

interface CdEntryMeta {
  entryName: string;
  compSize: number;
  uncompSize: number;
}

interface ExtractWalkStats {
  files: number;
  bytes: number;
}

interface SearchCacheEntry {
  fetchedAt: number;
  page: CommunitySearchPage;
}

interface RawGitHubOwner {
  avatar_url?: string;
}

interface RawGitHubRepoItem {
  full_name?: string;
  name?: string;
  default_branch?: string;
  description?: string | null;
  stargazers_count?: number;
  pushed_at?: string;
  updated_at?: string;
  owner?: RawGitHubOwner;
  homepage?: string | null;
  html_url?: string;
}

interface RepoCompatCacheEntry {
  checkedAt: number;
  compatible: boolean;
}

const REPO_COMPAT_CACHE_TTL_MS = 60 * 60 * 1000; // 1 hour
const REPO_COMPAT_CACHE_MAX = 300;
const REPO_COMPAT_CONCURRENCY = 6;
const repoCompatCache: Map<string, RepoCompatCacheEntry> = new Map<string, RepoCompatCacheEntry>();

interface RepoCompatCheckResult {
  compatible: boolean;
  decided: boolean;
}

interface FilterReposResult {
  items: RawGitHubRepoItem[];
  hasUndecided: boolean;
}

function isKnownDesktopOnlyRepoMetadata(item: RawGitHubRepoItem): boolean {
  const haystack = `${item.full_name ?? ''} ${item.name ?? ''}`.toLowerCase();
  const blockedKeywords: string[] = [
    'taskbar-lyrics',
    'discord-presence',
    'discord-mygo',
    'status-bar',
    'wasapi',
    'identify-songs',
    'global-hotkeys'
  ];
  for (let i = 0; i < blockedKeywords.length; i++) {
    if (haystack.indexOf(blockedKeywords[i]) >= 0) {
      return true;
    }
  }
  return false;
}

async function checkRepoManifestCompatible(
  repoFullName: string,
  defaultBranch: string,
  bypassCache: boolean = false
): Promise<RepoCompatCheckResult> {
  const key = repoFullName.toLowerCase();
  if (!bypassCache) {
    const cached = repoCompatCache.get(key);
    if (cached !== undefined && Date.now() - cached.checkedAt < REPO_COMPAT_CACHE_TTL_MS) {
      return { compatible: cached.compatible, decided: true };
    }
  }

  const branch = defaultBranch.trim().length > 0 ? defaultBranch.trim() : 'main';
  const encodedBranch = branch
    .split('/')
    .map((seg: string): string => encodeURIComponent(seg))
    .join('/');
  const rawUrl = `https://raw.githubusercontent.com/${repoFullName}/${encodedBranch}/plugin.json`;
  const req = http.createHttp();
  let decided = false;
  let compatible = true;
  try {
    const headers: Record<string, string> = {
      'Accept': 'application/json, text/plain, */*',
      'User-Agent': GITHUB_USER_AGENT
    };
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      header: headers,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 4500,
      readTimeout: 6000,
      maxLimit: 256 * 1024
    };
    const resp = await req.request(rawUrl, options);
    const status = Number(resp.responseCode);
    const body = typeof resp.result === 'string' ? resp.result : '';
    if (status === 404) {
      // No root plugin.json — cannot be installed directly
      compatible = false;
      decided = true;
    } else if (status >= 200 && status < 300 && body.length > 0) {
      const procList = parseRawProcessPermissions(body);
      if (procList === null) {
        compatible = false;
      } else {
        compatible = analyzeProcessCompatibility(procList).supported;
      }
      decided = true;
    }
  } catch (_) {
    // Transient network error: keep item in list; prepareFromZipInternal enforces final check on install
  } finally {
    try {
      req.destroy();
    } catch (_) {
      // ignore
    }
  }

  if (decided) {
    if (repoCompatCache.size >= REPO_COMPAT_CACHE_MAX) {
      repoCompatCache.clear();
    }
    repoCompatCache.set(key, { checkedAt: Date.now(), compatible });
  }
  return { compatible, decided };
}

async function filterCompatibleRepos(
  rawItems: RawGitHubRepoItem[],
  bypassCache: boolean = false
): Promise<FilterReposResult> {
  const candidates: RawGitHubRepoItem[] = [];
  for (let i = 0; i < rawItems.length; i++) {
    const it = rawItems[i];
    if (!it || typeof it.full_name !== 'string' || it.full_name.length === 0) {
      continue;
    }
    if (isKnownDesktopOnlyRepoMetadata(it)) {
      continue;
    }
    candidates.push(it);
  }

  const keepFlags: boolean[] = new Array<boolean>(candidates.length).fill(true);
  let hasUndecided = false;
  let cursor = 0;
  const workerCount = Math.min(REPO_COMPAT_CONCURRENCY, candidates.length);
  const workers: Promise<void>[] = [];
  for (let w = 0; w < workerCount; w++) {
    workers.push(
      (async (): Promise<void> => {
        while (cursor < candidates.length) {
          const idx = cursor++;
          const it = candidates[idx];
          const fullName = it.full_name ?? '';
          const branch = typeof it.default_branch === 'string' ? it.default_branch : 'main';
          const check = await checkRepoManifestCompatible(fullName, branch, bypassCache);
          keepFlags[idx] = check.compatible;
          if (!check.decided) {
            hasUndecided = true;
          }
        }
      })()
    );
  }
  await Promise.all(workers);

  const kept: RawGitHubRepoItem[] = [];
  for (let i = 0; i < candidates.length; i++) {
    if (keepFlags[i]) {
      kept.push(candidates[i]);
    }
  }
  return { items: kept, hasUndecided };
}

interface RawGitHubSearchResponse {
  total_count?: number;
  items?: RawGitHubRepoItem[];
}

interface RawGitHubAsset {
  name?: string;
  browser_download_url?: string;
}

interface RawGitHubRelease {
  tag_name?: string;
  name?: string;
  zipball_url?: string;
  assets?: RawGitHubAsset[];
}

interface RawGitHubCommit {
  sha?: string;
}

interface RawOrigin {
  repo?: string;
  version?: string;
}

const searchCache: Map<string, SearchCacheEntry> = new Map<string, SearchCacheEntry>();

function isUnsafePathSegment(name: string): boolean {
  return (
    name.length === 0 ||
    name === '.' ||
    name === '..' ||
    name.indexOf('/') >= 0 ||
    name.indexOf('\\') >= 0 ||
    name.indexOf('\0') >= 0
  );
}

function pathExists(targetPath: string): boolean {
  try {
    return fs.accessSync(targetPath);
  } catch (_) {
    return false;
  }
}

function safeCloseFile(file: fs.File | null): void {
  if (file === null) {
    return;
  }
  try {
    fs.closeSync(file);
  } catch (_) {
    // ignore
  }
}

function safeUnlink(targetPath: string): void {
  try {
    if (pathExists(targetPath)) {
      fs.unlinkSync(targetPath);
    }
  } catch (_) {
    // ignore
  }
}

export function ensureDirectory(dirPath: string): void {
  try {
    if (!fs.accessSync(dirPath)) {
      fs.mkdirSync(dirPath, true);
    }
  } catch (_) {
    try {
      fs.mkdirSync(dirPath, true);
    } catch (_e) {
      // ignore
    }
  }
}

export function removeDirectoryRecursive(targetPath: string): void {
  const clean = targetPath.trim();
  if (
    clean.length === 0 ||
    clean === '/' ||
    clean === '.' ||
    clean === '..' ||
    clean.endsWith('/.') ||
    clean.endsWith('/..') ||
    clean.indexOf('\0') >= 0
  ) {
    return;
  }
  let stat: fs.Stat;
  try {
    stat = fs.lstatSync(clean);
  } catch (_) {
    return;
  }
  try {
    if (stat.isSymbolicLink()) {
      fs.unlinkSync(clean);
      return;
    }
    if (stat.isDirectory()) {
      const entries = fs.listFileSync(clean);
      for (let i = 0; i < entries.length; i++) {
        const entry = entries[i];
        if (isUnsafePathSegment(entry)) {
          continue;
        }
        removeDirectoryRecursive(`${clean}/${entry}`);
      }
      fs.rmdirSync(clean);
    } else {
      fs.unlinkSync(clean);
    }
  } catch (_) {
    // ignore cleanup failures
  }
}

function copyRecursive(srcPath: string, dstPath: string): void {
  const stat = fs.lstatSync(srcPath);
  if (stat.isSymbolicLink()) {
    throw new Error('Refusing to copy symbolic link in plugin directory');
  }
  if (stat.isDirectory()) {
    ensureDirectory(dstPath);
    const entries = fs.listFileSync(srcPath);
    for (let i = 0; i < entries.length; i++) {
      const entry = entries[i];
      if (isUnsafePathSegment(entry)) {
        throw new Error(`Unsafe entry name in plugin directory: "${entry}"`);
      }
      copyRecursive(`${srcPath}/${entry}`, `${dstPath}/${entry}`);
    }
  } else {
    fs.copyFileSync(srcPath, dstPath);
  }
}

function moveDirectory(srcPath: string, dstPath: string): void {
  try {
    fs.renameSync(srcPath, dstPath);
  } catch (_) {
    copyRecursive(srcPath, dstPath);
    removeDirectoryRecursive(srcPath);
  }
}

export function readPluginOrigin(pluginDir: string): PluginOrigin {
  const originPath = `${pluginDir}/.origin.json`;
  try {
    if (!fs.accessSync(originPath)) {
      return { repo: '', version: '' };
    }
    const text = fs.readTextSync(originPath);
    const parsed = JSON.parse(text) as RawOrigin;
    return {
      repo: typeof parsed.repo === 'string' ? parsed.repo : '',
      version: typeof parsed.version === 'string' ? parsed.version : ''
    };
  } catch (_) {
    return { repo: '', version: '' };
  }
}

function writePluginOrigin(pluginDir: string, origin: PluginOrigin): void {
  const originPath = `${pluginDir}/.origin.json`;
  const partPath = `${originPath}.part`;
  let file: fs.File | null = null;
  try {
    file = fs.openSync(
      partPath,
      fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC
    );
    const bytes = stringToUtf8Bytes(JSON.stringify(origin, null, 2));
    fs.writeSync(file.fd, bytes.buffer);
    fs.closeSync(file);
    file = null;
    fs.renameSync(partPath, originPath);
  } catch (e) {
    safeCloseFile(file);
    safeUnlink(partPath);
    throw e instanceof Error ? e : new Error(String(e));
  }
}

export function parseGitHubRepo(input: string): string {
  let s = input.trim();
  if (s.length === 0) {
    throw new Error('GitHub repository cannot be empty');
  }

  const lower = s.toLowerCase();
  if (lower.startsWith('https://github.com/')) {
    s = s.substring('https://github.com/'.length);
  } else if (lower.startsWith('http://github.com/')) {
    s = s.substring('http://github.com/'.length);
  } else if (lower.startsWith('https://www.github.com/')) {
    s = s.substring('https://www.github.com/'.length);
  } else if (lower.startsWith('http://www.github.com/')) {
    s = s.substring('http://www.github.com/'.length);
  } else if (lower.startsWith('ssh://git@github.com/')) {
    s = s.substring('ssh://git@github.com/'.length);
  } else if (lower.startsWith('github.com/')) {
    s = s.substring('github.com/'.length);
  } else if (lower.startsWith('www.github.com/')) {
    s = s.substring('www.github.com/'.length);
  } else if (lower.startsWith('git@github.com:')) {
    s = s.substring('git@github.com:'.length);
  }

  const hashIdx = s.indexOf('#');
  if (hashIdx >= 0) {
    s = s.substring(0, hashIdx);
  }
  const queryIdx = s.indexOf('?');
  if (queryIdx >= 0) {
    s = s.substring(0, queryIdx);
  }

  while (s.startsWith('/')) {
    s = s.substring(1);
  }
  while (s.endsWith('/')) {
    s = s.substring(0, s.length - 1);
  }

  const parts = s.split('/');
  if (parts.length < 2) {
    throw new Error(`Invalid GitHub repository "${input}". Expected "owner/repo" or GitHub URL.`);
  }
  const owner = parts[0].trim();
  let repo = parts[1].trim();
  if (repo.toLowerCase().endsWith('.git')) {
    repo = repo.substring(0, repo.length - 4);
  }
  const segPattern = /^[A-Za-z0-9._-]+$/;
  if (
    !segPattern.test(owner) ||
    !segPattern.test(repo) ||
    owner === '.' ||
    owner === '..' ||
    repo === '.' ||
    repo === '..'
  ) {
    throw new Error(`Invalid GitHub repository "${input}"`);
  }
  return `${owner}/${repo}`;
}

export function shortPluginName(repoName: string): string {
  const slashIdx = repoName.lastIndexOf('/');
  const base = slashIdx >= 0 ? repoName.substring(slashIdx + 1) : repoName;
  const stripped = base.replace(/^mygo-music-(?:plugin-)?/i, '');
  return stripped.length > 0 ? stripped : base;
}

interface HttpTextResult {
  status: number;
  body: string;
}

async function httpGetJson(url: string): Promise<HttpTextResult> {
  const req = http.createHttp();
  try {
    const headers: Record<string, string> = {
      'Accept': GITHUB_API_ACCEPT,
      'User-Agent': GITHUB_USER_AGENT
    };
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      header: headers,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 15000,
      readTimeout: 25000,
      maxLimit: 5 * 1024 * 1024
    };
    const resp = await req.request(url, options);
    const status = Number(resp.responseCode);
    const body = typeof resp.result === 'string' ? resp.result : '';
    return { status, body };
  } catch (err) {
    throw new Error(formatErrorMessage(err as Object));
  } finally {
    try {
      req.destroy();
    } catch (_) {
      // ignore
    }
  }
}

async function httpDownloadToFile(url: string, destPath: string): Promise<void> {
  const req = http.createHttp();
  try {
    const headers: Record<string, string> = {
      'Accept': 'application/octet-stream, application/zip, */*',
      'User-Agent': GITHUB_USER_AGENT
    };
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      header: headers,
      expectDataType: http.HttpDataType.ARRAY_BUFFER,
      connectTimeout: 20000,
      readTimeout: 60000,
      maxLimit: MAX_ZIP_BYTES
    };
    const resp = await req.request(url, options);
    const status = Number(resp.responseCode);
    if (status < 200 || status >= 300) {
      throw new Error(`Download failed with HTTP ${status}`);
    }
    if (!(resp.result instanceof ArrayBuffer) || resp.result.byteLength === 0) {
      throw new Error('Downloaded plugin archive is empty');
    }
    if (resp.result.byteLength > MAX_ZIP_BYTES) {
      throw new Error(`Downloaded plugin archive exceeds maximum size (${MAX_ZIP_BYTES} bytes)`);
    }
    const tmpPath = `${destPath}.tmp`;
    let file: fs.File | null = null;
    try {
      file = fs.openSync(
        tmpPath,
        fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC
      );
      fs.writeSync(file.fd, resp.result);
      fs.closeSync(file);
      file = null;
      fs.renameSync(tmpPath, destPath);
    } catch (writeErr) {
      safeCloseFile(file);
      safeUnlink(tmpPath);
      throw new Error(formatErrorMessage(writeErr as Object));
    }
  } catch (err) {
    throw new Error(formatErrorMessage(err as Object));
  } finally {
    try {
      req.destroy();
    } catch (_) {
      // ignore
    }
  }
}

export async function searchCommunityPlugins(
  query: string,
  page: number,
  forceRefresh: boolean = false
): Promise<CommunitySearchPage> {
  const safePage = page > 0 ? Math.floor(page) : 1;
  const trimmedQuery = query.trim();
  const cacheKey = `${trimmedQuery.toLowerCase()}::${safePage}`;
  if (!forceRefresh) {
    const cached = searchCache.get(cacheKey);
    if (cached !== undefined && Date.now() - cached.fetchedAt < SEARCH_CACHE_TTL_MS) {
      return cached.page;
    }
  }

  const qParts = trimmedQuery.length > 0
    ? `topic:mygo-music-plugin archived:false ${trimmedQuery}`
    : 'topic:mygo-music-plugin archived:false';
  const url =
    `https://api.github.com/search/repositories?q=${encodeURIComponent(qParts)}` +
    `&sort=stars&order=desc&per_page=${SEARCH_PER_PAGE}&page=${safePage}`;

  const res = await httpGetJson(url);
  if (res.status < 200 || res.status >= 300) {
    throw new Error(`GitHub search failed (HTTP ${res.status})`);
  }

  let parsed: RawGitHubSearchResponse;
  try {
    parsed = JSON.parse(res.body) as RawGitHubSearchResponse;
  } catch (_) {
    throw new Error('GitHub search returned invalid JSON');
  }
  const total = typeof parsed.total_count === 'number' ? parsed.total_count : 0;
  const rawItems: RawGitHubRepoItem[] = Array.isArray(parsed.items) ? parsed.items : [];
  const rawCount = rawItems.length;
  const filterRes = await filterCompatibleRepos(rawItems, forceRefresh);
  const compatibleItems = filterRes.items;
  const items: CommunityPlugin[] = [];
  for (let i = 0; i < compatibleItems.length; i++) {
    const it = compatibleItems[i];
    if (!it || typeof it.full_name !== 'string') {
      continue;
    }
    const repoName = it.name ?? it.full_name;
    items.push({
      repo: it.full_name,
      name: repoName,
      shortName: shortPluginName(repoName),
      description: typeof it.description === 'string' ? it.description : '',
      stars: typeof it.stargazers_count === 'number' ? it.stargazers_count : 0,
      updatedAt: it.pushed_at ?? it.updated_at ?? '',
      avatarUrl: it.owner?.avatar_url ?? '',
      homepage: typeof it.homepage === 'string' ? it.homepage : '',
      htmlUrl: it.html_url ?? `https://github.com/${it.full_name}`
    });
  }

  const result: CommunitySearchPage = {
    items,
    total,
    more: safePage * SEARCH_PER_PAGE < total && rawCount === SEARCH_PER_PAGE
  };
  if (!filterRes.hasUndecided) {
    if (searchCache.size >= SEARCH_CACHE_MAX) {
      searchCache.clear();
    }
    searchCache.set(cacheKey, { fetchedAt: Date.now(), page: result });
  }
  return result;
}

function isPlatformNeutralZipAsset(assetName: string): boolean {
  const lower = assetName.toLowerCase();
  if (!lower.endsWith('.zip')) {
    return false;
  }
  for (let i = 0; i < PLATFORM_MARKERS.length; i++) {
    if (lower.indexOf(PLATFORM_MARKERS[i]) >= 0) {
      return false;
    }
  }
  return true;
}

export async function fetchLatestRelease(repo: string): Promise<LatestReleaseInfo> {
  const releaseUrl = `https://api.github.com/repos/${repo}/releases/latest`;
  const res = await httpGetJson(releaseUrl);
  if (res.status >= 200 && res.status < 300) {
    let rel: RawGitHubRelease;
    try {
      rel = JSON.parse(res.body) as RawGitHubRelease;
    } catch (_) {
      throw new Error(`Invalid JSON in latest release response for ${repo}`);
    }
    const version = (rel.tag_name ?? rel.name ?? '').trim();
    let downloadUrl = '';
    if (Array.isArray(rel.assets)) {
      for (let i = 0; i < rel.assets.length; i++) {
        const asset = rel.assets[i];
        if (
          asset &&
          typeof asset.name === 'string' &&
          typeof asset.browser_download_url === 'string' &&
          isPlatformNeutralZipAsset(asset.name)
        ) {
          downloadUrl = asset.browser_download_url;
          break;
        }
      }
    }
    if (downloadUrl.length === 0 && typeof rel.zipball_url === 'string') {
      downloadUrl = rel.zipball_url;
    }
    if (downloadUrl.length > 0) {
      return {
        version: version.length > 0 ? version : 'latest',
        downloadUrl
      };
    }
  } else if (res.status !== 404) {
    throw new Error(`Failed to fetch release for ${repo} (HTTP ${res.status})`);
  }

  // Fallback to default branch HEAD commit
  const commitUrl = `https://api.github.com/repos/${repo}/commits/HEAD`;
  const commitRes = await httpGetJson(commitUrl);
  if (commitRes.status < 200 || commitRes.status >= 300) {
    throw new Error(`Failed to fetch HEAD commit for ${repo} (HTTP ${commitRes.status})`);
  }
  let commit: RawGitHubCommit;
  try {
    commit = JSON.parse(commitRes.body) as RawGitHubCommit;
  } catch (_) {
    throw new Error(`Invalid JSON in HEAD commit response for ${repo}`);
  }
  const sha = (commit.sha ?? '').trim();
  if (sha.length === 0) {
    throw new Error(`Repository ${repo} returned empty HEAD commit`);
  }
  const shortSha = sha.length > 7 ? sha.substring(0, 7) : sha;
  return {
    version: shortSha,
    downloadUrl: `https://api.github.com/repos/${repo}/zipball/${sha}`
  };
}

function locatePluginRoot(extractDir: string): string {
  if (pathExists(`${extractDir}/plugin.json`)) {
    return extractDir;
  }
  let entries: string[] = [];
  try {
    entries = fs.listFileSync(extractDir);
  } catch (e) {
    const msg = e instanceof Error ? e.message : String(e);
    throw new Error(`Failed to inspect extracted plugin archive: ${msg}`);
  }
  const candidateDirs: string[] = [];
  for (let i = 0; i < entries.length; i++) {
    const name = entries[i];
    if (name.startsWith('.') || name === '__MACOSX' || isUnsafePathSegment(name)) {
      continue;
    }
    const full = `${extractDir}/${name}`;
    try {
      const st = fs.lstatSync(full);
      if (!st.isSymbolicLink() && st.isDirectory()) {
        candidateDirs.push(full);
      }
    } catch (_) {
      // skip
    }
  }
  if (candidateDirs.length === 1 && pathExists(`${candidateDirs[0]}/plugin.json`)) {
    return candidateDirs[0];
  }
  throw new Error('Invalid plugin archive: plugin.json not found at root or single subfolder');
}

function readUint16LE(buf: Uint8Array, offset: number): number {
  return buf[offset] | (buf[offset + 1] << 8);
}

function readUint32LE(buf: Uint8Array, offset: number): number {
  return (
    (buf[offset]) |
    (buf[offset + 1] << 8) |
    (buf[offset + 2] << 16) |
    (buf[offset + 3] << 24)
  ) >>> 0;
}

function isSafeZipEntryPath(entryPath: string): boolean {
  if (entryPath.length === 0) {
    return false;
  }
  if (entryPath.indexOf('\0') >= 0 || entryPath.indexOf('\\') >= 0 || entryPath.indexOf(':') >= 0) {
    return false;
  }
  if (entryPath.startsWith('/')) {
    return false;
  }
  const parts = entryPath.split('/');
  for (let i = 0; i < parts.length; i++) {
    if (parts[i] === '..') {
      return false;
    }
  }
  return true;
}

function hasZip64ExtraField(buf: Uint8Array, start: number, extraLen: number): boolean {
  let pos = start;
  const end = start + extraLen;
  while (pos + 4 <= end) {
    const headerId = readUint16LE(buf, pos);
    const dataSize = readUint16LE(buf, pos + 2);
    if (headerId === 0x0001) {
      return true;
    }
    if (pos + 4 + dataSize > end) {
      break;
    }
    pos += 4 + dataSize;
  }
  return false;
}

function validateZipEntriesSafe(zipPath: string): void {
  const file = fs.openSync(zipPath, fs.OpenMode.READ_ONLY);
  try {
    const stat = fs.statSync(file.fd);
    const size = stat.size;
    if (size < 22) {
      throw new Error('Invalid plugin archive: file is too small to be a ZIP');
    }
    if (size > MAX_ZIP_BYTES) {
      throw new Error(`Plugin archive exceeds maximum size (${MAX_ZIP_BYTES} bytes)`);
    }

    const tailLen = Math.min(size, 65557);
    const tailOffset = size - tailLen;
    const tailBuf = new ArrayBuffer(tailLen);
    const readTail = fs.readSync(file.fd, tailBuf, { offset: tailOffset, length: tailLen });
    const tail = new Uint8Array(tailBuf, 0, readTail);

    let eocdPos = -1;
    for (let i = tail.length - 22; i >= 0; i--) {
      if (tail[i] === 0x50 && tail[i + 1] === 0x4b && tail[i + 2] === 0x05 && tail[i + 3] === 0x06) {
        const commentLen = readUint16LE(tail, i + 20);
        if (i + 22 + commentLen === tail.length) {
          eocdPos = i;
          break;
        }
      }
    }
    if (eocdPos < 0) {
      throw new Error('Invalid plugin archive: missing ZIP end-of-central-directory');
    }

    const entryCount = readUint16LE(tail, eocdPos + 10);
    const cdSize = readUint32LE(tail, eocdPos + 12);
    const cdOffset = readUint32LE(tail, eocdPos + 16);

    if (entryCount === 0xffff || cdSize === 0xffffffff || cdOffset === 0xffffffff) {
      throw new Error('ZIP64 plugin archives are not supported');
    }
    if (entryCount > MAX_ZIP_ENTRIES) {
      throw new Error(`Plugin archive contains too many entries (${entryCount})`);
    }
    if (cdSize > MAX_ZIP_CD_BYTES || cdOffset + cdSize > size) {
      throw new Error('Invalid plugin archive: corrupt ZIP central directory');
    }

    const cdBuf = new ArrayBuffer(cdSize);
    const readCd = fs.readSync(file.fd, cdBuf, { offset: cdOffset, length: cdSize });
    if (readCd < cdSize) {
      throw new Error('Invalid plugin archive: short read on ZIP central directory');
    }
    const cd = new Uint8Array(cdBuf, 0, readCd);

    const cdByOffset: Map<number, CdEntryMeta> = new Map<number, CdEntryMeta>();
    let cursor = 0;
    let totalUncompressed = 0;
    for (let idx = 0; idx < entryCount; idx++) {
      if (cursor + 46 > cd.length) {
        throw new Error('Invalid plugin archive: truncated ZIP central directory entry');
      }
      const sig = readUint32LE(cd, cursor);
      if (sig !== 0x02014b50) {
        throw new Error('Invalid plugin archive: bad ZIP central directory signature');
      }
      const verMadeBy = readUint16LE(cd, cursor + 4);
      const cdFlags = readUint16LE(cd, cursor + 8);
      const compSize = readUint32LE(cd, cursor + 20);
      const uncompSize = readUint32LE(cd, cursor + 24);
      const nameLen = readUint16LE(cd, cursor + 28);
      const extraLen = readUint16LE(cd, cursor + 30);
      const commentLen = readUint16LE(cd, cursor + 32);
      const diskStart = readUint16LE(cd, cursor + 34);
      const extAttr = readUint32LE(cd, cursor + 38);
      const localHeaderOffset = readUint32LE(cd, cursor + 42);

      if (cursor + 46 + nameLen + extraLen + commentLen > cd.length) {
        throw new Error('Invalid plugin archive: truncated ZIP entry metadata');
      }
      if ((cdFlags & 0x0001) !== 0) {
        throw new Error('Encrypted plugin archives are not supported');
      }
      if (
        compSize === 0xffffffff ||
        uncompSize === 0xffffffff ||
        localHeaderOffset === 0xffffffff ||
        diskStart === 0xffff ||
        hasZip64ExtraField(cd, cursor + 46 + nameLen, extraLen)
      ) {
        throw new Error('ZIP64 plugin archives are not supported');
      }

      // Block Unix symlinks inside plugin archives
      if ((verMadeBy >>> 8) === 3) {
        const unixMode = (extAttr >>> 16) & 0o170000;
        if (unixMode === 0o120000) {
          throw new Error('Unsafe plugin archive: symbolic links are not allowed');
        }
      }

      totalUncompressed += uncompSize;
      if (totalUncompressed > MAX_EXTRACTED_BYTES) {
        throw new Error('Plugin archive exceeds maximum uncompressed size limit');
      }

      const nameBytes = new Uint8Array(nameLen);
      for (let b = 0; b < nameLen; b++) {
        nameBytes[b] = cd[cursor + 46 + b];
      }
      const entryName = utf8BytesToString(nameBytes);
      if (!isSafeZipEntryPath(entryName)) {
        throw new Error(`Unsafe path in plugin archive: "${entryName}"`);
      }

      if (cdByOffset.has(localHeaderOffset)) {
        throw new Error('Invalid plugin archive: duplicate local file header offset');
      }
      cdByOffset.set(localHeaderOffset, { entryName, compSize, uncompSize });

      cursor += 46 + nameLen + extraLen + commentLen;
    }

    // Dual-validation: scan Local File Headers from offset 0 to cdOffset
    let lfhOffset = 0;
    let lfhCount = 0;
    let lfhTotalUncomp = 0;
    const headerBuf = new ArrayBuffer(30);
    const ddSigBuf = new ArrayBuffer(4);

    while (lfhOffset < cdOffset) {
      if (lfhOffset + 30 > cdOffset) {
        throw new Error('Invalid plugin archive: truncated ZIP local file header');
      }
      const readHdr = fs.readSync(file.fd, headerBuf, { offset: lfhOffset, length: 30 });
      if (readHdr < 30) {
        throw new Error('Invalid plugin archive: short read on ZIP local file header');
      }
      const hdr = new Uint8Array(headerBuf, 0, 30);
      const lfhSig = readUint32LE(hdr, 0);
      if (lfhSig !== 0x04034b50) {
        throw new Error('Invalid plugin archive: bad ZIP local file header signature');
      }

      lfhCount++;
      if (lfhCount > MAX_ZIP_ENTRIES) {
        throw new Error(`Plugin archive contains too many local entries (${lfhCount})`);
      }

      const lfhFlags = readUint16LE(hdr, 6);
      const lfhCompSize = readUint32LE(hdr, 18);
      const lfhUncompSize = readUint32LE(hdr, 22);
      const lfhNameLen = readUint16LE(hdr, 26);
      const lfhExtraLen = readUint16LE(hdr, 28);

      if ((lfhFlags & 0x0001) !== 0) {
        throw new Error('Encrypted plugin archives are not supported');
      }
      if (lfhCompSize === 0xffffffff || lfhUncompSize === 0xffffffff) {
        throw new Error('ZIP64 plugin archives are not supported');
      }

      const metaEnd = lfhOffset + 30 + lfhNameLen + lfhExtraLen;
      if (metaEnd > cdOffset) {
        throw new Error('Invalid plugin archive: truncated ZIP local header metadata');
      }

      const metaLen = lfhNameLen + lfhExtraLen;
      const metaBuf = new ArrayBuffer(metaLen);
      const readMeta = metaLen > 0
        ? fs.readSync(file.fd, metaBuf, { offset: lfhOffset + 30, length: metaLen })
        : 0;
      if (readMeta < metaLen) {
        throw new Error('Invalid plugin archive: short read on ZIP local header name/extra');
      }
      const metaBytes = new Uint8Array(metaBuf, 0, readMeta);
      if (lfhExtraLen > 0 && hasZip64ExtraField(metaBytes, lfhNameLen, lfhExtraLen)) {
        throw new Error('ZIP64 plugin archives are not supported');
      }

      const lfhNameBytes = new Uint8Array(lfhNameLen);
      for (let b = 0; b < lfhNameLen; b++) {
        lfhNameBytes[b] = metaBytes[b];
      }
      const lfhName = utf8BytesToString(lfhNameBytes);
      if (!isSafeZipEntryPath(lfhName)) {
        throw new Error(`Unsafe path in plugin archive local header: "${lfhName}"`);
      }

      const cdEntry = cdByOffset.get(lfhOffset);
      if (cdEntry === undefined) {
        throw new Error('Invalid plugin archive: local file header missing from central directory');
      }
      if (cdEntry.entryName !== lfhName) {
        throw new Error('Invalid plugin archive: local and central directory entry names differ');
      }

      const hasDataDescriptor = (lfhFlags & 0x0008) !== 0;
      if (!hasDataDescriptor) {
        if (lfhCompSize !== cdEntry.compSize || lfhUncompSize !== cdEntry.uncompSize) {
          throw new Error('Invalid plugin archive: local and central directory entry sizes differ');
        }
      } else {
        if (lfhCompSize !== 0 && lfhCompSize !== cdEntry.compSize) {
          throw new Error('Invalid plugin archive: local header compressed size mismatch');
        }
        if (lfhUncompSize !== 0 && lfhUncompSize !== cdEntry.uncompSize) {
          throw new Error('Invalid plugin archive: local header uncompressed size mismatch');
        }
      }

      lfhTotalUncomp += cdEntry.uncompSize;
      if (lfhTotalUncomp > MAX_EXTRACTED_BYTES) {
        throw new Error('Plugin archive exceeds maximum uncompressed size limit');
      }

      let nextOffset = metaEnd + cdEntry.compSize;
      if (nextOffset > cdOffset) {
        throw new Error('Invalid plugin archive: local file payload exceeds central directory offset');
      }

      if (hasDataDescriptor) {
        if (nextOffset + 12 > cdOffset) {
          throw new Error('Invalid plugin archive: truncated ZIP data descriptor');
        }
        const readDd = fs.readSync(file.fd, ddSigBuf, { offset: nextOffset, length: 4 });
        if (readDd < 4) {
          throw new Error('Invalid plugin archive: short read on ZIP data descriptor');
        }
        const ddSig = readUint32LE(new Uint8Array(ddSigBuf, 0, 4), 0);
        const ddLen = ddSig === 0x08074b50 ? 16 : 12;
        if (nextOffset + ddLen > cdOffset) {
          throw new Error('Invalid plugin archive: truncated ZIP data descriptor');
        }
        nextOffset += ddLen;
      }

      lfhOffset = nextOffset;
    }

    if (lfhCount !== entryCount || lfhOffset !== cdOffset) {
      throw new Error('Invalid plugin archive: local file headers do not match central directory');
    }
  } finally {
    safeCloseFile(file);
  }
}

function walkAndVerifyExtractedTree(currentPath: string, stats: ExtractWalkStats): void {
  const st = fs.lstatSync(currentPath);
  if (st.isSymbolicLink()) {
    throw new Error('Unsafe plugin archive: extracted symbolic links are not allowed');
  }
  if (st.isDirectory()) {
    const entries = fs.listFileSync(currentPath);
    for (let i = 0; i < entries.length; i++) {
      const name = entries[i];
      if (isUnsafePathSegment(name)) {
        throw new Error(`Unsafe extracted entry name: "${name}"`);
      }
      walkAndVerifyExtractedTree(`${currentPath}/${name}`, stats);
    }
  } else {
    stats.files++;
    if (stats.files > MAX_ZIP_ENTRIES) {
      throw new Error(`Plugin archive exceeds maximum extracted file count (${MAX_ZIP_ENTRIES})`);
    }
    stats.bytes += st.size;
    if (stats.bytes > MAX_EXTRACTED_BYTES) {
      throw new Error('Plugin archive exceeds maximum extracted size limit');
    }
  }
}

function verifyExtractedTreeSafe(extractDir: string): void {
  const stats: ExtractWalkStats = { files: 0, bytes: 0 };
  walkAndVerifyExtractedTree(extractDir, stats);
}

function validatePluginSyntax(mainFilePath: string, mainRelPath: string): void {
  let source: string;
  try {
    source = fs.readTextSync(mainFilePath);
  } catch (e) {
    const msg = e instanceof Error ? e.message : String(e);
    throw new Error(`Failed to read plugin entry ${mainRelPath}: ${msg}`);
  }
  const isTs = mainRelPath.toLowerCase().endsWith('.ts');
  const wrapped = wrapPluginModule(source, isTs);
  if (jsvm === undefined || jsvm === null || typeof jsvm.createVM !== 'function') {
    return;
  }
  const tempVmId = `molly_syntax_${Date.now()}_${Math.floor(Math.random() * 10000)}`;
  const created = jsvm.createVM(tempVmId, 64);
  if (!created) {
    return;
  }
  try {
    const rawRes = jsvm.evalScript(tempVmId, `new Function(${JSON.stringify(wrapped)});`, mainRelPath);
    if (typeof rawRes === 'string' && rawRes.length > 0) {
      const parsed = JSON.parse(rawRes) as EvalScriptResult;
      if (parsed && parsed.ok === false) {
        throw new Error(parsed.error ?? rawRes);
      }
    }
  } catch (e) {
    const msg = e instanceof Error ? e.message : String(e);
    throw new Error(`Plugin syntax error in ${mainRelPath}: ${msg}`);
  } finally {
    try {
      jsvm.destroyVM(tempVmId);
    } catch (_) {
      // ignore
    }
  }
}

async function prepareFromZipInternal(
  stagingZipPath: string,
  stagingDir: string,
  repo: string,
  version: string,
  existing?: PluginSource,
  language: 'zh-CN' | 'en' = 'zh-CN'
): Promise<PendingPluginInstall> {
  try {
    validateZipEntriesSafe(stagingZipPath);
    const extractDir = `${stagingDir}/extracted`;
    ensureDirectory(extractDir);
    await zlib.decompressFile(stagingZipPath, extractDir);
    verifyExtractedTreeSafe(extractDir);

    const pluginRoot = locatePluginRoot(extractDir);
    if (pluginRoot !== extractDir && !pluginRoot.startsWith(`${extractDir}/`)) {
      throw new Error('Invalid plugin archive: resolved root escapes extraction directory');
    }
    const manifestText = fs.readTextSync(`${pluginRoot}/plugin.json`);
    const manifest = parseManifest(manifestText, pluginRoot);
    const procCompat = analyzeProcessCompatibility(manifest.permissions.process);
    if (!procCompat.supported) {
      const binsPreview = procCompat.unsupportedBins.slice(0, 3).join(', ');
      throw new Error(language === 'zh-CN'
        ? `该插件依赖电脑端本地程序（${binsPreview}），暂不支持在手机端运行`
        : `Desktop-only plugin (${binsPreview}) is not supported on mobile`);
    }
    validatePluginSyntax(`${pluginRoot}/${manifest.main}`, manifest.main);

    const matchedExisting = existing && existing.id === manifest.id ? existing : undefined;
    const isUpdate = matchedExisting !== undefined;

    const newNetworkHosts: string[] = [];
    const newProcessPrograms: string[] = [];

    if (matchedExisting !== undefined) {
      const oldNet = matchedExisting.manifest.permissions.network;
      for (let i = 0; i < manifest.permissions.network.length; i++) {
        const h = manifest.permissions.network[i];
        if (!patternCoveredByNetwork(h, oldNet)) {
          newNetworkHosts.push(h);
        }
      }
      const oldProc = matchedExisting.manifest.permissions.process;
      const oldHasAllProc = oldProc.indexOf('*') >= 0;
      for (let i = 0; i < manifest.permissions.process.length; i++) {
        const p = manifest.permissions.process[i];
        if (!oldHasAllProc && oldProc.indexOf(p) < 0) {
          newProcessPrograms.push(p);
        }
      }
    } else {
      for (let i = 0; i < manifest.permissions.network.length; i++) {
        newNetworkHosts.push(manifest.permissions.network[i]);
      }
      for (let i = 0; i < manifest.permissions.process.length; i++) {
        newProcessPrograms.push(manifest.permissions.process[i]);
      }
    }

    const asksMorePermissions = newNetworkHosts.length > 0 || newProcessPrograms.length > 0;
    const resolvedVersion = version.length > 0 ? version : manifest.version;

    return {
      stagingDir,
      pluginRoot,
      manifest,
      repo,
      version: resolvedVersion,
      isUpdate,
      asksMorePermissions,
      newNetworkHosts,
      newProcessPrograms
    };
  } catch (e) {
    removeDirectoryRecursive(stagingDir);
    throw e instanceof Error ? e : new Error(String(e));
  }
}

export async function prepareFromRepo(
  repoInput: string,
  pluginsDir: string,
  existing?: PluginSource,
  language: 'zh-CN' | 'en' = 'zh-CN'
): Promise<PendingPluginInstall> {
  const repo = parseGitHubRepo(repoInput);
  const latest = await fetchLatestRelease(repo);
  ensureDirectory(pluginsDir);

  const stagingDir = `${pluginsDir}/.staging-${Date.now()}-${Math.floor(Math.random() * 10000)}`;
  ensureDirectory(stagingDir);
  const zipPath = `${stagingDir}/package.zip`;

  try {
    await httpDownloadToFile(latest.downloadUrl, zipPath);
  } catch (e) {
    removeDirectoryRecursive(stagingDir);
    throw e instanceof Error ? e : new Error(formatErrorMessage(e as Object));
  }

  return prepareFromZipInternal(zipPath, stagingDir, repo, latest.version, existing, language);
}

export async function prepareFromZip(
  zipPath: string,
  pluginsDir: string,
  existing?: PluginSource,
  language: 'zh-CN' | 'en' = 'zh-CN'
): Promise<PendingPluginInstall> {
  if (!pathExists(zipPath)) {
    throw new Error(`ZIP file not found: ${zipPath}`);
  }
  ensureDirectory(pluginsDir);
  const stagingDir = `${pluginsDir}/.staging-${Date.now()}-${Math.floor(Math.random() * 10000)}`;
  ensureDirectory(stagingDir);
  const localZip = `${stagingDir}/package.zip`;

  try {
    fs.copyFileSync(zipPath, localZip);
  } catch (e) {
    removeDirectoryRecursive(stagingDir);
    throw e instanceof Error ? e : new Error(formatErrorMessage(e as Object));
  }

  return prepareFromZipInternal(localZip, stagingDir, '', '', existing, language);
}

export function swapStagingWithBackup(
  pending: PendingPluginInstall,
  pluginsDir: string
): StagedSwapResult {
  if (isUnsafePathSegment(pending.manifest.id)) {
    throw new Error(`Unsafe plugin id: "${pending.manifest.id}"`);
  }
  ensureDirectory(pluginsDir);
  const destDir = `${pluginsDir}/${pending.manifest.id}`;
  const backupDir = `${pluginsDir}/.backup-${pending.manifest.id}-${Date.now()}`;
  let hadBackup = false;

  try {
    if (pathExists(destDir)) {
      moveDirectory(destDir, backupDir);
      hadBackup = true;
    }

    moveDirectory(pending.pluginRoot, destDir);

    if (pending.repo.length > 0) {
      writePluginOrigin(destDir, {
        repo: pending.repo,
        version: pending.version
      });
    }

    removeDirectoryRecursive(pending.stagingDir);
    return {
      installedDir: destDir,
      backupDir: hadBackup ? backupDir : ''
    };
  } catch (e) {
    // Roll back on failure (also clean up any partially copied destDir)
    if (hadBackup && pathExists(backupDir)) {
      try {
        if (pathExists(destDir)) {
          removeDirectoryRecursive(destDir);
        }
        moveDirectory(backupDir, destDir);
      } catch (_) {
        // ignore rollback error
      }
    } else if (!hadBackup && pathExists(destDir)) {
      removeDirectoryRecursive(destDir);
    }
    removeDirectoryRecursive(pending.stagingDir);
    throw e instanceof Error ? e : new Error(String(e));
  }
}

export function finalizeInstallBackup(backupDir: string): void {
  if (backupDir.length > 0) {
    removeDirectoryRecursive(backupDir);
  }
}

export function rollbackInstallBackup(installedDir: string, backupDir: string): void {
  try {
    if (installedDir.length > 0) {
      removeDirectoryRecursive(installedDir);
    }
    if (backupDir.length > 0 && fs.accessSync(backupDir)) {
      moveDirectory(backupDir, installedDir);
    }
  } catch (_) {
    // ignore rollback error
  }
}

export function commitInstall(pending: PendingPluginInstall, pluginsDir: string): string {
  const swapped = swapStagingWithBackup(pending, pluginsDir);
  finalizeInstallBackup(swapped.backupDir);
  return swapped.installedDir;
}

export function cleanupStagingDir(stagingDir: string): void {
  if (stagingDir.length > 0) {
    removeDirectoryRecursive(stagingDir);
  }
}
