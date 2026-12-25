/**
 * Plugin manifest parser, validator, locale loader, translator, and version comparator.
 * Compatible with MyGo Music `plugin.json` specification.
 * Strict ArkTS compliant.
 */

import { fileIo as fs } from '@kit.CoreFileKit';
import {
  HeaderKind,
  NavItem,
  PlaybackMode,
  PluginManifest,
  PluginPermissions,
  PluginSettingDef,
  PluginSettingOption,
  PluginSettingType,
  RequestHeaderRule
} from '../model/MusicModels';
import { validateRequestHeaders } from './RequestHeadersEngine';

export const COMPAT_APP_VERSION = '1.0.0';

const ID_PATTERN = /^[A-Za-z0-9][A-Za-z0-9_.-]*$/;
const VALID_SETTING_TYPES: string[] = ['text', 'password', 'boolean', 'select'];
const VALID_BUILTINS: string[] = ['home', 'liked', 'savedAlbums', 'stations', 'shows'];

interface RawPermissions {
  network?: boolean | string[];
  process?: boolean | string[];
}

interface RawRequestHeaderRule {
  hosts?: string[];
  kinds?: string[];
  headers?: Record<string, string>;
}

interface RawSettingOption {
  value?: string;
  label?: string;
}

interface RawSettingDef {
  key?: string;
  label?: string;
  help?: string;
  link?: string;
  type?: string;
  options?: RawSettingOption[];
}

interface RawNavItem {
  title?: string;
  page?: string;
  builtin?: string;
  icon?: string;
}

interface RawManifest {
  id?: string;
  name?: string;
  version?: string;
  minAppVersion?: string;
  main?: string;
  icon?: string;
  playback?: string;
  permissions?: RawPermissions;
  requestHeaders?: RawRequestHeaderRule[];
  settings?: RawSettingDef[];
  navigation?: RawNavItem[];
}

export function isSafeRelativePath(relPath: string): boolean {
  const trimmed = relPath.trim();
  if (trimmed.length === 0) {
    return false;
  }
  if (trimmed.startsWith('/') || trimmed.startsWith('\\') || trimmed.indexOf('\\') >= 0) {
    return false;
  }
  if (trimmed.indexOf('\0') >= 0) {
    return false;
  }
  const parts = trimmed.split('/');
  for (let i = 0; i < parts.length; i++) {
    if (parts[i] === '..' || parts[i] === '.') {
      return false;
    }
  }
  return true;
}

function normalizeVersionParts(ver: string): number[] | null {
  let s = ver.trim();
  if (s.startsWith('v') || s.startsWith('V')) {
    s = s.substring(1);
  }
  const dashIdx = s.indexOf('-');
  if (dashIdx >= 0) {
    s = s.substring(0, dashIdx);
  }
  const plusIdx = s.indexOf('+');
  if (plusIdx >= 0) {
    s = s.substring(0, plusIdx);
  }
  if (s.length === 0) {
    return null;
  }
  const segs = s.split('.');
  const nums: number[] = [];
  for (let i = 0; i < segs.length; i++) {
    if (!/^\d+$/.test(segs[i])) {
      return null;
    }
    nums.push(Number(segs[i]));
  }
  return nums;
}

export function compareNumericVersions(a: string, b: string): number {
  const pa = normalizeVersionParts(a) ?? [0];
  const pb = normalizeVersionParts(b) ?? [0];
  const maxLen = Math.max(pa.length, pb.length);
  for (let i = 0; i < maxLen; i++) {
    const va = i < pa.length ? pa[i] : 0;
    const vb = i < pb.length ? pb[i] : 0;
    if (va < vb) {
      return -1;
    }
    if (va > vb) {
      return 1;
    }
  }
  return 0;
}

export function isVersionNewer(latest: string, installed: string): boolean {
  const l = latest.trim();
  const ins = installed.trim();
  if (l.length === 0 || l === ins) {
    return false;
  }
  const pl = normalizeVersionParts(l);
  const pi = normalizeVersionParts(ins);
  if (pl !== null && pi !== null) {
    return compareNumericVersions(l, ins) > 0;
  }
  // Fallback for commit-SHA versions
  return l !== ins;
}

function normalizePermissionList(val: boolean | string[] | undefined): string[] {
  if (val === undefined || val === false) {
    return [];
  }
  if (val === true) {
    return ['*'];
  }
  if (!Array.isArray(val)) {
    return [];
  }
  const out: string[] = [];
  const seen = new Set<string>();
  for (let i = 0; i < val.length; i++) {
    const item = typeof val[i] === 'string' ? val[i].trim() : '';
    if (item.length > 0 && !seen.has(item)) {
      seen.add(item);
      out.push(item);
    }
  }
  return out;
}

function parseRequestHeaderRules(rawRules: RawRequestHeaderRule[] | undefined): RequestHeaderRule[] {
  const rules: RequestHeaderRule[] = [];
  if (!Array.isArray(rawRules)) {
    return rules;
  }
  for (let i = 0; i < rawRules.length; i++) {
    const r = rawRules[i];
    if (!r || typeof r !== 'object') {
      continue;
    }
    const hosts: string[] = [];
    if (Array.isArray(r.hosts)) {
      for (let h = 0; h < r.hosts.length; h++) {
        if (typeof r.hosts[h] === 'string' && r.hosts[h].trim().length > 0) {
          hosts.push(r.hosts[h].trim());
        }
      }
    }
    const kinds: HeaderKind[] = [];
    if (Array.isArray(r.kinds)) {
      for (let k = 0; k < r.kinds.length; k++) {
        const kv = r.kinds[k];
        if (kv === 'image' || kv === 'audio') {
          kinds.push(kv);
        } else {
          throw new Error(`requestHeaders[${i}]: unsupported kind "${String(kv)}"`);
        }
      }
    }
    const headers: Record<string, string> = {};
    if (r.headers && typeof r.headers === 'object') {
      const keys = Object.keys(r.headers);
      for (let j = 0; j < keys.length; j++) {
        const key = keys[j];
        const val = r.headers[key];
        if (typeof val === 'string') {
          headers[key] = val;
        }
      }
    }
    rules.push({ hosts, kinds, headers });
  }
  return rules;
}

function parseSettings(rawSettings: RawSettingDef[] | undefined): PluginSettingDef[] {
  const out: PluginSettingDef[] = [];
  if (!Array.isArray(rawSettings)) {
    return out;
  }
  for (let i = 0; i < rawSettings.length; i++) {
    const s = rawSettings[i];
    if (!s || typeof s !== 'object') {
      continue;
    }
    const key = typeof s.key === 'string' ? s.key.trim() : '';
    if (key.length === 0) {
      continue;
    }
    const label = typeof s.label === 'string' && s.label.trim().length > 0 ? s.label.trim() : key;
    let typeStr: PluginSettingType = 'text';
    if (typeof s.type === 'string' && VALID_SETTING_TYPES.indexOf(s.type) >= 0) {
      typeStr = s.type as PluginSettingType;
    }
    const def: PluginSettingDef = {
      key,
      label,
      type: typeStr
    };
    if (typeof s.help === 'string' && s.help.length > 0) {
      def.help = s.help;
    }
    if (typeof s.link === 'string' && s.link.length > 0) {
      def.link = s.link;
    }
    if (Array.isArray(s.options) && s.options.length > 0) {
      const opts: PluginSettingOption[] = [];
      for (let j = 0; j < s.options.length; j++) {
        const o = s.options[j];
        if (o && typeof o.value === 'string') {
          opts.push({
            value: o.value,
            label: typeof o.label === 'string' && o.label.length > 0 ? o.label : o.value
          });
        }
      }
      if (opts.length > 0) {
        def.options = opts;
      }
    }
    out.push(def);
  }
  return out;
}

function parseNavigation(rawNav: RawNavItem[] | undefined): NavItem[] {
  const out: NavItem[] = [];
  if (!Array.isArray(rawNav)) {
    return out;
  }
  for (let i = 0; i < rawNav.length; i++) {
    const n = rawNav[i];
    if (!n || typeof n !== 'object') {
      continue;
    }
    const item: NavItem = {};
    if (typeof n.builtin === 'string' && VALID_BUILTINS.indexOf(n.builtin) >= 0) {
      item.builtin = n.builtin;
    }
    if (typeof n.title === 'string' && n.title.length > 0) {
      item.title = n.title;
    }
    if (typeof n.page === 'string' && n.page.length > 0) {
      item.page = n.page;
    }
    if (typeof n.icon === 'string' && n.icon.length > 0) {
      item.icon = n.icon;
    }
    if (item.builtin !== undefined || item.page !== undefined) {
      out.push(item);
    }
  }
  return out;
}

export function parseManifest(jsonText: string, pluginDir: string): PluginManifest {
  let raw: RawManifest;
  try {
    raw = JSON.parse(jsonText) as RawManifest;
  } catch (e) {
    throw new Error(`Invalid plugin.json: ${String(e)}`);
  }
  if (!raw || typeof raw !== 'object') {
    throw new Error('plugin.json must be a JSON object');
  }

  const id = typeof raw.id === 'string' ? raw.id.trim() : '';
  if (!ID_PATTERN.test(id)) {
    throw new Error(`Invalid plugin id "${id}" (must match ^[A-Za-z0-9][A-Za-z0-9_.-]*$)`);
  }
  if (id.toLowerCase() === 'local') {
    throw new Error('Plugin id "local" is reserved');
  }

  const name = typeof raw.name === 'string' && raw.name.trim().length > 0 ? raw.name.trim() : id;
  const version = typeof raw.version === 'string' && raw.version.trim().length > 0 ? raw.version.trim() : '0.0.0';
  const minAppVersion = typeof raw.minAppVersion === 'string' ? raw.minAppVersion.trim() : '';

  if (minAppVersion.length > 0 && compareNumericVersions(COMPAT_APP_VERSION, minAppVersion) < 0) {
    throw new Error(`Plugin "${id}" requires app version >= ${minAppVersion} (current ${COMPAT_APP_VERSION})`);
  }

  const main = typeof raw.main === 'string' ? raw.main.trim() : '';
  if (!isSafeRelativePath(main)) {
    throw new Error(`Invalid plugin main path "${main}"`);
  }
  if (pluginDir.length > 0) {
    const mainFullPath = `${pluginDir}/${main}`;
    if (!fs.accessSync(mainFullPath)) {
      throw new Error(`Plugin main file not found: ${main}`);
    }
  }

  const icon = typeof raw.icon === 'string' ? raw.icon.trim() : '';
  if (icon.length > 0) {
    if (!isSafeRelativePath(icon)) {
      throw new Error(`Invalid plugin icon path "${icon}"`);
    }
    if (pluginDir.length > 0 && !fs.accessSync(`${pluginDir}/${icon}`)) {
      throw new Error(`Plugin icon file not found: ${icon}`);
    }
  }

  let playback: PlaybackMode = 'stream';
  if (raw.playback !== undefined) {
    if (raw.playback === 'stream' || raw.playback === 'remote') {
      playback = raw.playback;
    } else {
      throw new Error(`Invalid playback mode "${String(raw.playback)}"`);
    }
  }

  const permissions: PluginPermissions = {
    network: normalizePermissionList(raw.permissions?.network),
    process: normalizePermissionList(raw.permissions?.process)
  };

  const requestHeaders = parseRequestHeaderRules(raw.requestHeaders);
  validateRequestHeaders(requestHeaders, permissions);

  const settings = parseSettings(raw.settings);
  const navigation = parseNavigation(raw.navigation);

  return {
    id,
    name,
    version,
    minAppVersion,
    main,
    icon,
    playback,
    permissions,
    requestHeaders,
    settings,
    navigation
  };
}

export function loadLocales(pluginDir: string): Map<string, Record<string, string>> {
  const result = new Map<string, Record<string, string>>();
  const localesDir = `${pluginDir}/locales`;
  try {
    if (!fs.accessSync(localesDir)) {
      return result;
    }
    const files = fs.listFileSync(localesDir);
    for (let i = 0; i < files.length; i++) {
      const fileName = files[i];
      if (!fileName.endsWith('.json')) {
        continue;
      }
      const langKey = fileName.substring(0, fileName.length - 5);
      const filePath = `${localesDir}/${fileName}`;
      try {
        const text = fs.readTextSync(filePath);
        const parsed = JSON.parse(text) as Record<string, string>;
        if (parsed && typeof parsed === 'object') {
          const clean: Record<string, string> = {};
          const keys = Object.keys(parsed);
          for (let k = 0; k < keys.length; k++) {
            const key = keys[k];
            const val = parsed[key];
            if (typeof val === 'string') {
              clean[key] = val;
            }
          }
          result.set(langKey, clean);
        }
      } catch (_) {
        // Ignore malformed locale file
      }
    }
  } catch (_) {
    // No locales directory
  }
  return result;
}

function translateText(text: string, dict: Record<string, string> | undefined): string {
  if (!dict || text.length === 0) {
    return text;
  }
  const translated = dict[text];
  return typeof translated === 'string' && translated.length > 0 ? translated : text;
}

export interface ProcessCompatReport {
  supported: boolean;
  hasFfmpeg: boolean;
  hasYtdlp: boolean;
  hasCover: boolean;
  unsupportedBins: string[];
}

export function analyzeProcessCompatibility(patterns: string[]): ProcessCompatReport {
  let hasFfmpeg = false;
  let hasYtdlp = false;
  let hasCover = false;
  const unsupportedBins: string[] = [];
  const seen = new Set<string>();
  const runtimeHints: string[] = [];

  for (let i = 0; i < patterns.length; i++) {
    const raw = patterns[i].trim().replace(/[\\/]+$/, '');
    if (raw.length === 0) {
      continue;
    }
    let base = raw;
    const slash = Math.max(base.lastIndexOf('/'), base.lastIndexOf('\\'));
    if (slash >= 0 && slash + 1 < base.length) {
      base = base.substring(slash + 1);
    }
    const lower = base.toLowerCase();
    const norm = lower.endsWith('.exe') ? lower.substring(0, lower.length - 4) : lower;
    if (norm.indexOf('ffmpeg') >= 0) {
      hasFfmpeg = true;
      continue;
    }
    if (norm.indexOf('yt-dlp') >= 0) {
      hasYtdlp = true;
      continue;
    }
    if (norm.startsWith('cover-') || norm === 'cover') {
      hasCover = true;
      continue;
    }
    if (norm === 'node' || norm === 'deno' || norm === 'bun') {
      runtimeHints.push(base);
      continue;
    }
    if (base.length > 0 && !seen.has(base)) {
      seen.add(base);
      unsupportedBins.push(base);
    }
  }

  // Only tolerate node/deno/bun when paired with yt-dlp (e.g. yt-dlp JS runtime probing).
  if (!hasYtdlp && runtimeHints.length > 0) {
    for (let i = 0; i < runtimeHints.length; i++) {
      const hint = runtimeHints[i];
      if (!seen.has(hint)) {
        seen.add(hint);
        unsupportedBins.push(hint);
      }
    }
  }

  return {
    supported: unsupportedBins.length === 0,
    hasFfmpeg,
    hasYtdlp,
    hasCover,
    unsupportedBins
  };
}

export function parseRawProcessPermissions(jsonText: string): string[] | null {
  try {
    const raw = JSON.parse(jsonText) as RawManifest;
    if (!raw || typeof raw !== 'object') {
      return null;
    }
    const id = typeof raw.id === 'string' ? raw.id.trim() : '';
    const main = typeof raw.main === 'string' ? raw.main.trim() : '';
    if (!ID_PATTERN.test(id) || !isSafeRelativePath(main)) {
      return null;
    }
    return normalizePermissionList(raw.permissions?.process);
  } catch (_) {
    return null;
  }
}

export function translateManifest(
  manifest: PluginManifest,
  dict: Record<string, string> | undefined
): PluginManifest {
  if (!dict) {
    return manifest;
  }
  const translatedSettings: PluginSettingDef[] = [];
  for (let i = 0; i < manifest.settings.length; i++) {
    const s = manifest.settings[i];
    const copy: PluginSettingDef = {
      key: s.key,
      label: translateText(s.label, dict),
      type: s.type
    };
    if (s.help !== undefined) {
      copy.help = translateText(s.help, dict);
    }
    if (s.link !== undefined) {
      copy.link = s.link;
    }
    if (s.options !== undefined) {
      const opts: PluginSettingOption[] = [];
      for (let j = 0; j < s.options.length; j++) {
        opts.push({
          value: s.options[j].value,
          label: translateText(s.options[j].label, dict)
        });
      }
      copy.options = opts;
    }
    translatedSettings.push(copy);
  }

  const translatedNav: NavItem[] = [];
  for (let i = 0; i < manifest.navigation.length; i++) {
    const n = manifest.navigation[i];
    const copy: NavItem = {};
    if (n.builtin !== undefined) {
      copy.builtin = n.builtin;
    }
    if (n.title !== undefined) {
      copy.title = translateText(n.title, dict);
    }
    if (n.page !== undefined) {
      copy.page = n.page;
    }
    if (n.icon !== undefined) {
      copy.icon = n.icon;
    }
    translatedNav.push(copy);
  }

  return {
    id: manifest.id,
    name: translateText(manifest.name, dict),
    version: manifest.version,
    minAppVersion: manifest.minAppVersion,
    main: manifest.main,
    icon: manifest.icon,
    playback: manifest.playback,
    permissions: manifest.permissions,
    requestHeaders: manifest.requestHeaders,
    settings: translatedSettings,
    navigation: translatedNav
  };
}

export function formatVersionTag(ver: string): string {
  const trimmed = ver.trim();
  if (trimmed.length === 0) {
    return '';
  }
  if (trimmed.startsWith('v') || trimmed.startsWith('V')) {
    return `v${trimmed.substring(1)}`;
  }
  return `v${trimmed}`;
}
