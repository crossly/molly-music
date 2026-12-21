/**
 * Request header rule validator, placeholder resolver, and network host matcher.
 * Direct port of MyGo Music's `headers.go` rules.
 * Strict ArkTS compliant.
 */

import { HeaderKind, PluginPermissions, RequestHeaderRule } from '../model/MusicModels';

const BANNED_HEADERS: string[] = ['host', 'content-length'];

function stripPort(hostOrAuthority: string): string {
  const s = hostOrAuthority.trim().toLowerCase();
  if (s.length === 0) {
    return '';
  }
  if (s.startsWith('[')) {
    const close = s.indexOf(']');
    if (close >= 0) {
      return s.substring(0, close + 1);
    }
    return s;
  }
  const colonIdx = s.lastIndexOf(':');
  if (colonIdx >= 0) {
    return s.substring(0, colonIdx);
  }
  return s;
}

export function extractHostname(rawUrl: string): string {
  const trimmed = rawUrl.trim();
  const schemeIdx = trimmed.indexOf('://');
  if (schemeIdx < 0) {
    return '';
  }
  const rest = trimmed.substring(schemeIdx + 3);
  let end = rest.length;
  const slashIdx = rest.indexOf('/');
  if (slashIdx >= 0 && slashIdx < end) {
    end = slashIdx;
  }
  const queryIdx = rest.indexOf('?');
  if (queryIdx >= 0 && queryIdx < end) {
    end = queryIdx;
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
  return stripPort(authority);
}

export function matchesHostPattern(pattern: string, host: string): boolean {
  const p = pattern.trim().toLowerCase();
  const h = stripPort(host);
  if (p.length === 0 || h.length === 0) {
    return false;
  }
  if (p === '*') {
    return true;
  }
  if (p.startsWith('*.')) {
    const suffix = p.substring(1); // includes leading '.'
    return h.length > suffix.length && h.endsWith(suffix);
  }
  return h === p;
}

export function networkAllowsHost(network: string[], host: string): boolean {
  if (network.length === 0) {
    return false;
  }
  const cleanHost = stripPort(host);
  if (cleanHost.length === 0) {
    return false;
  }
  for (let i = 0; i < network.length; i++) {
    if (matchesHostPattern(network[i], cleanHost)) {
      return true;
    }
  }
  return false;
}

export function patternCoveredByNetwork(rulePattern: string, network: string[]): boolean {
  const rp = rulePattern.trim().toLowerCase();
  if (rp.length === 0 || network.length === 0) {
    return false;
  }
  for (let i = 0; i < network.length; i++) {
    const np = network[i].trim().toLowerCase();
    if (np === '*') {
      return true;
    }
    if (rp === '*') {
      continue;
    }
    if (np === rp) {
      return true;
    }
    if (rp.startsWith('*.')) {
      if (np.startsWith('*.')) {
        const npSuffix = np.substring(1); // ".example.com"
        const rpDomain = rp.substring(2); // "sub.example.com"
        if (rpDomain.endsWith(npSuffix)) {
          return true;
        }
      }
    } else if (matchesHostPattern(np, rp)) {
      return true;
    }
  }
  return false;
}

function isBannedHeaderName(name: string): boolean {
  const lower = name.trim().toLowerCase();
  for (let i = 0; i < BANNED_HEADERS.length; i++) {
    if (lower === BANNED_HEADERS[i]) {
      return true;
    }
  }
  return false;
}

function hasCrlf(value: string): boolean {
  return value.indexOf('\r') >= 0 || value.indexOf('\n') >= 0;
}

function isValidHeaderName(name: string): boolean {
  if (name.length === 0) {
    return false;
  }
  for (let i = 0; i < name.length; i++) {
    const c = name.charCodeAt(i);
    if (c <= 32 || c >= 127 || name.charAt(i) === ':') {
      return false;
    }
  }
  return true;
}

export function validateRequestHeaders(
  rules: RequestHeaderRule[],
  permissions: PluginPermissions
): void {
  for (let r = 0; r < rules.length; r++) {
    const rule = rules[r];
    if (!rule.hosts || rule.hosts.length === 0) {
      throw new Error(`requestHeaders[${r}]: hosts must be a non-empty array`);
    }
    for (let h = 0; h < rule.hosts.length; h++) {
      const hostPattern = rule.hosts[h].trim();
      if (hostPattern.length === 0) {
        throw new Error(`requestHeaders[${r}]: empty host pattern`);
      }
      if (!patternCoveredByNetwork(hostPattern, permissions.network)) {
        throw new Error(
          `requestHeaders[${r}]: host "${hostPattern}" is not permitted by permissions.network`
        );
      }
    }

    if (!rule.kinds || rule.kinds.length === 0) {
      throw new Error(`requestHeaders[${r}]: kinds must be a non-empty array`);
    }
    for (let k = 0; k < rule.kinds.length; k++) {
      const kind = rule.kinds[k];
      if (kind !== 'image' && kind !== 'audio') {
        throw new Error(`requestHeaders[${r}]: invalid kind "${String(kind)}"`);
      }
    }

    const headerKeys = Object.keys(rule.headers);
    if (headerKeys.length === 0) {
      throw new Error(`requestHeaders[${r}]: headers must be non-empty`);
    }
    for (let i = 0; i < headerKeys.length; i++) {
      const key = headerKeys[i];
      const val = rule.headers[key];
      if (!isValidHeaderName(key)) {
        throw new Error(`requestHeaders[${r}]: invalid header name "${key}"`);
      }
      if (isBannedHeaderName(key)) {
        throw new Error(`requestHeaders[${r}]: header "${key}" is forbidden`);
      }
      if (hasCrlf(val)) {
        throw new Error(`requestHeaders[${r}]: header "${key}" value contains CR/LF`);
      }
    }
  }
}

interface ExpandResult {
  ok: boolean;
  value: string;
}

function expandPlaceholders(
  template: string,
  getSetting: (key: string) => string,
  getStorageRaw: (key: string) => string
): ExpandResult {
  let out = '';
  let i = 0;
  const len = template.length;

  while (i < len) {
    const open = template.indexOf('{', i);
    if (open < 0) {
      out += template.substring(i);
      break;
    }
    const close = template.indexOf('}', open + 1);
    if (close < 0) {
      out += template.substring(i);
      break;
    }
    out += template.substring(i, open);
    const token = template.substring(open + 1, close);
    if (token.startsWith('setting:')) {
      const key = token.substring('setting:'.length).trim();
      const val = key.length > 0 ? getSetting(key) : '';
      if (val.length === 0 || hasCrlf(val)) {
        return { ok: false, value: '' };
      }
      out += val;
    } else if (token.startsWith('storage:')) {
      const key = token.substring('storage:'.length).trim();
      const val = key.length > 0 ? getStorageRaw(key) : '';
      if (val.length === 0 || hasCrlf(val)) {
        return { ok: false, value: '' };
      }
      out += val;
    } else {
      out += template.substring(open, close + 1);
    }
    i = close + 1;
  }

  if (out.length === 0 || hasCrlf(out)) {
    return { ok: false, value: '' };
  }
  return { ok: true, value: out };
}

export function resolveHeadersFor(
  rules: RequestHeaderRule[],
  permissions: PluginPermissions,
  url: string,
  kind: HeaderKind,
  getSetting: (key: string) => string,
  getStorageRaw: (key: string) => string
): Record<string, string> | null {
  if (rules.length === 0) {
    return null;
  }
  const host = extractHostname(url);
  if (host.length === 0 || !networkAllowsHost(permissions.network, host)) {
    return null;
  }

  const out: Record<string, string> = {};
  const lowerToKey = new Map<string, string>();
  let count = 0;

  for (let r = 0; r < rules.length; r++) {
    const rule = rules[r];
    let kindMatched = false;
    for (let k = 0; k < rule.kinds.length; k++) {
      if (rule.kinds[k] === kind) {
        kindMatched = true;
        break;
      }
    }
    if (!kindMatched) {
      continue;
    }

    let hostMatched = false;
    for (let h = 0; h < rule.hosts.length; h++) {
      if (matchesHostPattern(rule.hosts[h], host)) {
        hostMatched = true;
        break;
      }
    }
    if (!hostMatched) {
      continue;
    }

    const keys = Object.keys(rule.headers);
    for (let i = 0; i < keys.length; i++) {
      const name = keys[i];
      if (!isValidHeaderName(name) || isBannedHeaderName(name)) {
        continue;
      }
      const expanded = expandPlaceholders(rule.headers[name], getSetting, getStorageRaw);
      if (!expanded.ok) {
        continue;
      }
      const lower = name.toLowerCase();
      const prevKey = lowerToKey.get(lower);
      if (prevKey !== undefined && prevKey !== name) {
        // Rebuild without stale casing key by keeping canonical key
        out[prevKey] = expanded.value;
      } else {
        if (prevKey === undefined) {
          count++;
          lowerToKey.set(lower, name);
        }
        out[name] = expanded.value;
      }
    }
  }

  return count > 0 ? out : null;
}

export function mergeAudioHeaders(
  streamHeaders: Record<string, string> | undefined,
  manifestHeaders: Record<string, string> | null
): Record<string, string> | undefined {
  const merged: Record<string, string> = {};
  const lowerToKey = new Map<string, string>();
  let count = 0;

  const applyMap = (src: Record<string, string> | null | undefined): void => {
    if (!src) {
      return;
    }
    const keys = Object.keys(src);
    for (let i = 0; i < keys.length; i++) {
      const key = keys[i];
      const val = src[key];
      if (typeof val !== 'string' || val.length === 0) {
        continue;
      }
      if (!isValidHeaderName(key) || isBannedHeaderName(key) || hasCrlf(val)) {
        continue;
      }
      const lower = key.toLowerCase();
      const existingKey = lowerToKey.get(lower);
      if (existingKey !== undefined) {
        merged[existingKey] = val;
      } else {
        lowerToKey.set(lower, key);
        merged[key] = val;
        count++;
      }
    }
  };

  applyMap(manifestHeaders);
  applyMap(streamHeaders);

  return count > 0 ? merged : undefined;
}
