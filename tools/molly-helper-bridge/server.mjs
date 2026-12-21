#!/usr/bin/env node
/**
 * Molly Helper Bridge — Zero-Dependency Companion Server for Molly Music (HarmonyOS NEXT)
 *
 * Allows MyGo Music plugins running inside HarmonyOS NEXT to invoke local/LAN CLI helpers
 * (yt-dlp, ffmpeg, ffprobe, librespot, soloist, bin/*) safely.
 *
 * Requirements: Node.js 18+ (zero external dependencies)
 *
 * Environment variables:
 *   PORT                             Listening port (default: 18960)
 *   HOST                             Bind address (default: 127.0.0.1)
 *   MOLLY_BRIDGE_TOKEN               Bearer token required in Authorization header on all routes
 *                                    (auto-generated when HOST is non-loopback and token is empty)
 *   MOLLY_BRIDGE_ALLOW_INTERPRETERS  Set to "1" to opt-in node/deno/bun/python/python3
 *   MOLLY_BRIDGE_ALLOWED_ORIGINS     Optional comma-separated browser Origin allowlist
 *   MOLLY_ALLOW_ALL                  Set to "1" or "true" to disable the default command allowlist
 */

import http from 'node:http';
import crypto from 'node:crypto';
import { spawn } from 'node:child_process';
import os from 'node:os';
import path from 'node:path';
import fs from 'node:fs';
import { fileURLToPath } from 'node:url';

const VERSION = '1.1.0';
const PORT = parsePort(process.env.PORT, 18960);
const HOST = (process.env.HOST || '127.0.0.1').trim() || '127.0.0.1';
const IS_LOOPBACK_BIND = isLoopbackHost(HOST);
const ENV_BRIDGE_TOKEN = (process.env.MOLLY_BRIDGE_TOKEN || '').trim();
const TOKEN_AUTO_GENERATED = !IS_LOOPBACK_BIND && !ENV_BRIDGE_TOKEN;
const BRIDGE_TOKEN = TOKEN_AUTO_GENERATED
  ? crypto.randomBytes(32).toString('hex')
  : ENV_BRIDGE_TOKEN;
const ALLOW_ALL = /^(1|true|yes)$/i.test((process.env.MOLLY_ALLOW_ALL || '').trim());
const ALLOW_INTERPRETERS = (process.env.MOLLY_BRIDGE_ALLOW_INTERPRETERS || '').trim() === '1';
const ALLOWED_ORIGINS = new Set(
  (process.env.MOLLY_BRIDGE_ALLOWED_ORIGINS || '')
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean)
);

const SPAWN_TIMEOUT_MS = 40_000;
const MAX_OUTPUT_BYTES = 16 * 1024 * 1024; // 16 MB
const MAX_BODY_BYTES = 4 * 1024 * 1024;    // 4 MB

const SCRIPT_DIR = path.dirname(fileURLToPath(import.meta.url));

const DEFAULT_ALLOWED_BASENAMES = [
  'yt-dlp',
  'ffmpeg',
  'ffprobe',
  'librespot',
  'soloist'
];

const INTERPRETER_BASENAMES = [
  'node',
  'deno',
  'bun',
  'python3',
  'python'
];

const ALLOWED_BASENAMES = new Set(
  ALLOW_INTERPRETERS
    ? [...DEFAULT_ALLOWED_BASENAMES, ...INTERPRETER_BASENAMES]
    : DEFAULT_ALLOWED_BASENAMES
);

const HEALTH_PROBE_TOOLS = (ALLOW_INTERPRETERS || ALLOW_ALL)
  ? [...DEFAULT_ALLOWED_BASENAMES, 'node', 'deno', 'bun', 'python3']
  : [...DEFAULT_ALLOWED_BASENAMES];

const EXTRA_SEARCH_DIRS = buildExtraSearchDirs();

function parsePort(raw, fallback) {
  const n = Number.parseInt(String(raw ?? ''), 10);
  if (Number.isInteger(n) && n > 0 && n <= 65535) {
    return n;
  }
  return fallback;
}

function normalizeHostLiteral(host) {
  const raw = String(host || '').trim().toLowerCase();
  if (raw.startsWith('[') && raw.endsWith(']')) {
    return raw.slice(1, -1);
  }
  return raw;
}

function isLoopbackHost(host) {
  const normalized = normalizeHostLiteral(host);
  return normalized === '127.0.0.1' || normalized === '::1' || normalized === 'localhost';
}

function buildExtraSearchDirs() {
  const dirs = [];
  const home = os.homedir();
  const candidates = [
    '/opt/homebrew/bin',
    '/opt/homebrew/sbin',
    '/usr/local/bin',
    '/usr/local/sbin',
    '/usr/bin',
    '/bin'
  ];
  if (home) {
    candidates.push(
      path.join(home, '.local', 'bin'),
      path.join(home, '.deno', 'bin'),
      path.join(home, '.bun', 'bin'),
      path.join(home, '.cargo', 'bin')
    );
  }
  for (const dir of candidates) {
    if (!dirs.includes(dir)) {
      dirs.push(dir);
    }
  }
  return dirs;
}

function getSearchDirs() {
  const envPath = process.env.PATH || '';
  const dirs = [];
  for (const part of envPath.split(path.delimiter)) {
    const trimmed = part.trim();
    if (trimmed && !dirs.includes(trimmed)) {
      dirs.push(trimmed);
    }
  }
  for (const extra of EXTRA_SEARCH_DIRS) {
    if (!dirs.includes(extra)) {
      dirs.push(extra);
    }
  }
  return dirs;
}

function buildChildEnv() {
  const dirs = getSearchDirs();
  return {
    ...process.env,
    PATH: dirs.join(path.delimiter)
  };
}

function isExecutableFile(filePath) {
  try {
    const stat = fs.statSync(filePath);
    if (!stat.isFile()) {
      return false;
    }
    if (process.platform === 'win32') {
      return true;
    }
    fs.accessSync(filePath, fs.constants.X_OK);
    return true;
  } catch {
    return false;
  }
}

function isWindowsBatchScript(filePath) {
  return /\.(cmd|bat)$/i.test(String(filePath || ''));
}

function makeWindowsBatchError(command, batchPath) {
  return (
    `Refusing to spawn Windows batch wrapper "${batchPath}" with shell: false ` +
    `(Node.js rejects .cmd/.bat without a shell with EINVAL). ` +
    `Please install the native .exe binary for "${command}" and place it on PATH.`
  );
}

/**
 * Resolves a command across directories.
 * On Windows, strictly prioritizes native `.exe` executables across all search
 * directories and never returns `.cmd`/`.bat` wrappers.
 */
function findInDirs(name, dirs) {
  const isWin = process.platform === 'win32';
  if (!isWin) {
    for (const dir of dirs) {
      const candidate = path.join(dir, name);
      if (isExecutableFile(candidate)) {
        return candidate;
      }
    }
    return null;
  }

  if (isWindowsBatchScript(name)) {
    return null;
  }

  const exeName = /\.exe$/i.test(name) ? name : `${name}.exe`;
  for (const dir of dirs) {
    const candidate = path.join(dir, exeName);
    if (isExecutableFile(candidate)) {
      return candidate;
    }
  }
  return null;
}

function findWindowsBatchInDirs(name, dirs) {
  if (process.platform !== 'win32') {
    return null;
  }
  const exts = isWindowsBatchScript(name) ? [''] : ['.cmd', '.bat'];
  for (const dir of dirs) {
    for (const ext of exts) {
      const candidate = path.join(dir, name + ext);
      if (isExecutableFile(candidate)) {
        return candidate;
      }
    }
  }
  return null;
}

/**
 * Checks whether a command refers to a safe relative `bin/<name>` helper
 * without path traversal.
 */
function parseBinHelperName(command) {
  if (typeof command !== 'string' || command.includes('\0')) {
    return null;
  }
  let normalized = command.trim().replace(/\\/g, '/');
  if (normalized.startsWith('./')) {
    normalized = normalized.slice(2);
  }
  if (!normalized.startsWith('bin/')) {
    return null;
  }
  const rest = normalized.slice(4);
  if (!rest || rest.includes('/') || rest === '.' || rest === '..') {
    return null;
  }
  if (!/^[A-Za-z0-9._-]+$/.test(rest)) {
    return null;
  }
  return rest;
}

function normalizeBasename(name) {
  const base = path.basename(name);
  return process.platform === 'win32' ? base.replace(/\.(exe|cmd|bat)$/i, '').toLowerCase() : base;
}

function resolveExplicitExecutable(command, resolvedAbs) {
  if (process.platform === 'win32') {
    if (isWindowsBatchScript(resolvedAbs)) {
      return {
        ok: false,
        status: 422,
        error: makeWindowsBatchError(command, resolvedAbs)
      };
    }
    if (!/\.exe$/i.test(resolvedAbs)) {
      const exeCandidate = `${resolvedAbs}.exe`;
      if (isExecutableFile(exeCandidate)) {
        return { ok: true, resolved: exeCandidate };
      }
      for (const batchExt of ['.cmd', '.bat']) {
        const batchCandidate = `${resolvedAbs}${batchExt}`;
        if (isExecutableFile(batchCandidate)) {
          return {
            ok: false,
            status: 422,
            error: makeWindowsBatchError(command, batchCandidate)
          };
        }
      }
    }
  }
  if (isExecutableFile(resolvedAbs)) {
    return { ok: true, resolved: resolvedAbs };
  }
  return { ok: false, status: 404, error: `Command "${command}" not found` };
}

/**
 * Validates and resolves a requested command to an executable path.
 * Returns { ok: true, resolved } or { ok: false, status, error }.
 */
function resolveCommand(rawCommand) {
  if (typeof rawCommand !== 'string') {
    return { ok: false, status: 400, error: 'Missing or invalid "command" string' };
  }
  const command = rawCommand.trim();
  if (!command || command.includes('\0') || command.includes('\n') || command.includes('\r')) {
    return { ok: false, status: 400, error: 'Invalid command name' };
  }

  const searchDirs = getSearchDirs();
  const binHelperName = parseBinHelperName(command);

  // 1. Safe bin/* helpers (always allowed)
  if (binHelperName !== null) {
    const localBinDirs = [
      path.join(process.cwd(), 'bin'),
      path.join(SCRIPT_DIR, 'bin')
    ];
    const localMatch = findInDirs(binHelperName, localBinDirs);
    if (localMatch) {
      return { ok: true, resolved: localMatch };
    }
    const pathMatch = findInDirs(binHelperName, searchDirs);
    if (pathMatch) {
      return { ok: true, resolved: pathMatch };
    }
    const batchMatch =
      findWindowsBatchInDirs(binHelperName, localBinDirs) ||
      findWindowsBatchInDirs(binHelperName, searchDirs);
    if (batchMatch) {
      return {
        ok: false,
        status: 422,
        error: makeWindowsBatchError(command, batchMatch)
      };
    }
    return {
      ok: false,
      status: 404,
      error: `Helper "${command}" not found in ./bin or PATH`
    };
  }

  const hasSeparator = command.includes('/') || command.includes('\\');
  const base = normalizeBasename(command);

  if (!ALLOW_ALL) {
    if (!ALLOWED_BASENAMES.has(base)) {
      const hint = INTERPRETER_BASENAMES.includes(base)
        ? 'Set MOLLY_BRIDGE_ALLOW_INTERPRETERS=1 to opt-in scripting interpreters.'
        : 'Set MOLLY_ALLOW_ALL=true to permit arbitrary commands.';
      return {
        ok: false,
        status: 403,
        error: `Command "${command}" is not in the safe allowlist. ${hint}`
      };
    }
    if (hasSeparator) {
      const resolvedAbs = path.resolve(command);
      const dir = path.dirname(resolvedAbs);
      const trustedDir = searchDirs.some((d) => path.resolve(d) === dir);
      if (!trustedDir) {
        return {
          ok: false,
          status: 403,
          error: `Explicit path "${command}" is outside trusted PATH directories`
        };
      }
      return resolveExplicitExecutable(command, resolvedAbs);
    }
  } else if (hasSeparator) {
    const resolvedAbs = path.resolve(command);
    return resolveExplicitExecutable(command, resolvedAbs);
  }

  const found = findInDirs(command, searchDirs);
  if (!found) {
    const batchMatch = findWindowsBatchInDirs(command, searchDirs);
    if (batchMatch) {
      return {
        ok: false,
        status: 422,
        error: makeWindowsBatchError(command, batchMatch)
      };
    }
    return {
      ok: false,
      status: 404,
      error: `Command "${command}" not found on PATH, /opt/homebrew/bin, or /usr/local/bin`
    };
  }
  return { ok: true, resolved: found };
}

const YTDLP_FORBIDDEN_FLAGS = new Set([
  '--exec',
  '--exec-before-download',
  '--alias',
  '--plugin-dirs'
]);

const YTDLP_CONFIG_FLAGS = new Set([
  '--config-locations',
  '--config-location'
]);

function validateYtDlpStdinConfig(stdinText) {
  if (!stdinText) {
    return { ok: true };
  }
  const lines = stdinText.split(/\r?\n/);
  for (const rawLine of lines) {
    const trimmed = rawLine.trim();
    if (!trimmed || trimmed.startsWith('#')) {
      continue;
    }
    const tokens = trimmed.split(/\s+/);
    for (let i = 0; i < tokens.length; i++) {
      const tok = tokens[i].toLowerCase();
      const eqIdx = tok.indexOf('=');
      const flag = eqIdx >= 0 ? tok.slice(0, eqIdx) : tok;
      if (YTDLP_FORBIDDEN_FLAGS.has(flag)) {
        return {
          ok: false,
          status: 403,
          error: `yt-dlp stdin config flag "${flag}" is blocked for security`
        };
      }
      if (YTDLP_CONFIG_FLAGS.has(flag)) {
        return {
          ok: false,
          status: 403,
          error: `Nested yt-dlp stdin config flag "${flag}" is blocked for security`
        };
      }
    }
  }
  return { ok: true };
}

/**
 * Blocks dangerous yt-dlp code-execution flags while permitting
 * `--config-locations -` / `--config-location -` for stdin cookie/config passing.
 */
function validateYtDlpArgs(args, stdinText) {
  let readsStdinConfig = false;
  for (let i = 0; i < args.length; i++) {
    const arg = args[i];
    if (arg === '--') {
      break;
    }
    const lower = arg.toLowerCase();
    const eqIdx = lower.indexOf('=');
    const flagName = eqIdx >= 0 ? lower.slice(0, eqIdx) : lower;

    if (YTDLP_FORBIDDEN_FLAGS.has(flagName)) {
      return {
        ok: false,
        status: 403,
        error: `yt-dlp flag "${flagName}" is blocked for security`
      };
    }

    if (YTDLP_CONFIG_FLAGS.has(flagName)) {
      let configValue;
      if (eqIdx >= 0) {
        configValue = arg.slice(eqIdx + 1);
      } else {
        configValue = args[i + 1];
        i += 1;
      }
      if (configValue !== '-') {
        return {
          ok: false,
          status: 403,
          error: `yt-dlp "${flagName}" only allows stdin ("-"); external config paths are blocked`
        };
      }
      readsStdinConfig = true;
    }
  }

  if (readsStdinConfig) {
    return validateYtDlpStdinConfig(stdinText);
  }
  return { ok: true };
}

function probeInstalledTools() {
  const dirs = getSearchDirs();
  const found = [];
  for (const tool of HEALTH_PROBE_TOOLS) {
    if (findInDirs(tool, dirs) !== null) {
      found.push(tool);
    }
  }
  return found;
}

function detectLanIps() {
  const interfaces = os.networkInterfaces();
  const preferred = [];
  const others = [];

  for (const [ifName, entries] of Object.entries(interfaces)) {
    if (!entries) continue;
    for (const entry of entries) {
      if (entry.family !== 'IPv4' || entry.internal) continue;
      const ip = entry.address;
      const isPrivate =
        ip.startsWith('192.168.') ||
        ip.startsWith('10.') ||
        /^172\.(1[6-9]|2\d|3[0-1])\./.test(ip);
      if (isPrivate && /^(en|eth|wlan|wi-fi)/i.test(ifName)) {
        preferred.push(ip);
      } else if (isPrivate) {
        others.unshift(ip);
      } else {
        others.push(ip);
      }
    }
  }
  const combined = [...preferred, ...others];
  return combined.length > 0 ? combined : ['127.0.0.1'];
}

function getAllowedHostnames() {
  const allowed = new Set(['localhost', '127.0.0.1', '::1']);
  const configured = normalizeHostLiteral(HOST);
  if (configured && configured !== '0.0.0.0' && configured !== '::') {
    allowed.add(configured);
  }
  const interfaces = os.networkInterfaces();
  for (const entries of Object.values(interfaces)) {
    if (!entries) continue;
    for (const entry of entries) {
      if (!entry.address) continue;
      const addr = entry.address.toLowerCase().split('%')[0];
      allowed.add(addr);
    }
  }
  return allowed;
}

function parseHostHeader(rawHost) {
  if (typeof rawHost !== 'string') {
    return null;
  }
  const trimmed = rawHost.trim();
  if (!trimmed || /[\s/@\\]/.test(trimmed)) {
    return null;
  }
  if (trimmed.startsWith('[')) {
    const endBracket = trimmed.indexOf(']');
    if (endBracket <= 1) {
      return null;
    }
    const rest = trimmed.slice(endBracket + 1);
    if (rest && !/^:\d{1,5}$/.test(rest)) {
      return null;
    }
    return trimmed.slice(1, endBracket).toLowerCase();
  }
  const firstColon = trimmed.indexOf(':');
  if (firstColon >= 0) {
    // Unbracketed IPv6 or extra colons are invalid in Host header
    if (trimmed.indexOf(':', firstColon + 1) >= 0) {
      return null;
    }
    const portPart = trimmed.slice(firstColon + 1);
    if (!/^\d{1,5}$/.test(portPart)) {
      return null;
    }
    return trimmed.slice(0, firstColon).toLowerCase();
  }
  return trimmed.toLowerCase();
}

function checkRequestSecurity(req) {
  // 1. Anti-DNS-Rebinding: validate Host header against loopback / configured HOST / local LAN IPs
  const hostname = parseHostHeader(req.headers['host']);
  if (!hostname || !getAllowedHostnames().has(hostname)) {
    return {
      ok: false,
      status: 403,
      error: 'Forbidden: Host header is not allowed (DNS rebinding protection)'
    };
  }

  // 2. Anti-CSRF: block browser Origin header unless explicitly opted-in
  const origin = req.headers['origin'];
  if (typeof origin === 'string' && origin.trim() !== '') {
    if (!ALLOWED_ORIGINS.has(origin.trim())) {
      return {
        ok: false,
        status: 403,
        error: 'Forbidden: browser Origin header is not allowed'
      };
    }
  }

  // 3. Anti-CSRF: block cross-site / same-site browser fetch requests
  const secFetchSite = typeof req.headers['sec-fetch-site'] === 'string'
    ? req.headers['sec-fetch-site'].trim().toLowerCase()
    : '';
  if (secFetchSite === 'cross-site' || secFetchSite === 'same-site') {
    return {
      ok: false,
      status: 403,
      error: `Forbidden: Sec-Fetch-Site "${secFetchSite}" is blocked`
    };
  }

  return { ok: true };
}

function sendJson(res, statusCode, payload) {
  const body = JSON.stringify(payload);
  res.writeHead(statusCode, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': Buffer.byteLength(body),
    'Cache-Control': 'no-store',
    'X-Content-Type-Options': 'nosniff'
  });
  res.end(body);
}

function checkAuth(req) {
  if (!BRIDGE_TOKEN) {
    return true;
  }
  const header = req.headers['authorization'];
  if (typeof header !== 'string') {
    return false;
  }
  const expected = `Bearer ${BRIDGE_TOKEN}`;
  const headerBuf = Buffer.from(header, 'utf8');
  const expectedBuf = Buffer.from(expected, 'utf8');
  if (headerBuf.length !== expectedBuf.length) {
    return false;
  }
  return crypto.timingSafeEqual(headerBuf, expectedBuf);
}

function readJsonBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let total = 0;
    let settled = false;

    req.on('data', (chunk) => {
      if (settled) return;
      total += chunk.length;
      if (total > MAX_BODY_BYTES) {
        settled = true;
        reject({ status: 413, message: 'Request body exceeds 4MB limit' });
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });

    req.on('end', () => {
      if (settled) return;
      settled = true;
      const raw = Buffer.concat(chunks).toString('utf8').trim();
      if (!raw) {
        resolve({});
        return;
      }
      try {
        const parsed = JSON.parse(raw);
        if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
          reject({ status: 400, message: 'JSON body must be an object' });
          return;
        }
        resolve(parsed);
      } catch {
        reject({ status: 400, message: 'Invalid JSON request body' });
      }
    });

    req.on('error', (err) => {
      if (settled) return;
      settled = true;
      reject({ status: 400, message: err.message || 'Request stream error' });
    });
  });
}

function runProcess(resolvedPath, args, stdinText) {
  return new Promise((resolve) => {
    if (process.platform === 'win32' && isWindowsBatchScript(resolvedPath)) {
      const msg = makeWindowsBatchError(path.basename(resolvedPath), resolvedPath);
      resolve({
        ok: false,
        exitCode: 126,
        stdout: '',
        stderr: msg,
        error: msg
      });
      return;
    }

    const stdoutChunks = [];
    const stderrChunks = [];
    let totalOutputBytes = 0;
    let outputTruncated = false;
    let timedOut = false;
    let settled = false;

    const child = spawn(resolvedPath, args, {
      shell: false,
      env: buildChildEnv(),
      windowsHide: true
    });

    let killGraceTimer = null;
    const timeoutTimer = setTimeout(() => {
      timedOut = true;
      try {
        child.kill('SIGTERM');
      } catch {
        // ignore
      }
      killGraceTimer = setTimeout(() => {
        try {
          child.kill('SIGKILL');
        } catch {
          // ignore
        }
      }, 2000);
    }, SPAWN_TIMEOUT_MS);

    function finish(exitCode, extraErr) {
      if (settled) return;
      settled = true;
      clearTimeout(timeoutTimer);
      if (killGraceTimer) {
        clearTimeout(killGraceTimer);
      }
      const stdout = Buffer.concat(stdoutChunks).toString('utf8');
      let stderr = Buffer.concat(stderrChunks).toString('utf8');
      if (extraErr) {
        stderr = stderr ? `${stderr}\n${extraErr}` : extraErr;
      }
      if (timedOut) {
        resolve({
          ok: false,
          exitCode: 124,
          stdout,
          stderr,
          error: `Process timed out after ${SPAWN_TIMEOUT_MS / 1000}s`
        });
        return;
      }
      if (outputTruncated) {
        resolve({
          ok: false,
          exitCode: exitCode ?? 1,
          stdout,
          stderr,
          error: 'Process output exceeded 16MB limit'
        });
        return;
      }
      resolve({
        ok: true,
        exitCode: typeof exitCode === 'number' ? exitCode : 1,
        stdout,
        stderr
      });
    }

    function appendChunk(target, chunk) {
      if (outputTruncated) return;
      if (totalOutputBytes + chunk.length > MAX_OUTPUT_BYTES) {
        const remaining = MAX_OUTPUT_BYTES - totalOutputBytes;
        if (remaining > 0) {
          target.push(chunk.subarray(0, remaining));
          totalOutputBytes += remaining;
        }
        outputTruncated = true;
        try {
          child.kill('SIGKILL');
        } catch {
          // ignore
        }
        return;
      }
      target.push(chunk);
      totalOutputBytes += chunk.length;
    }

    if (child.stdout) {
      child.stdout.on('data', (chunk) => appendChunk(stdoutChunks, chunk));
    }
    if (child.stderr) {
      child.stderr.on('data', (chunk) => appendChunk(stderrChunks, chunk));
    }

    if (child.stdin) {
      child.stdin.on('error', () => {
        // Ignore EPIPE when child exits before reading all stdin
      });
      if (typeof stdinText === 'string' && stdinText.length > 0) {
        child.stdin.write(stdinText);
      }
      child.stdin.end();
    }

    child.on('error', (err) => {
      finish(127, err.message || 'Failed to spawn process');
    });

    child.on('close', (code, signal) => {
      const exitCode = typeof code === 'number' ? code : (signal ? 128 : 1);
      finish(exitCode, timedOut ? `[molly-bridge] timed out after ${SPAWN_TIMEOUT_MS / 1000}s` : '');
    });
  });
}

function logLine(message) {
  const ts = new Date().toISOString().replace('T', ' ').slice(0, 19);
  console.log(`[${ts}] ${message}`);
}

const server = http.createServer(async (req, res) => {
  const method = (req.method || 'GET').toUpperCase();
  const rawUrl = req.url || '/';
  const pathname = rawUrl.split('?')[0].replace(/\/+$/, '') || '/';

  const secCheck = checkRequestSecurity(req);
  if (!secCheck.ok) {
    logLine(`BLOCK ${method} ${pathname} -> ${secCheck.status} ${secCheck.error}`);
    sendJson(res, secCheck.status, { ok: false, error: secCheck.error });
    return;
  }

  if (!checkAuth(req)) {
    sendJson(res, 401, { ok: false, error: 'Unauthorized: invalid or missing Bearer token' });
    return;
  }

  if (method === 'GET' && pathname === '/v1/health') {
    const tools = probeInstalledTools();
    sendJson(res, 200, {
      ok: true,
      version: VERSION,
      platform: process.platform,
      arch: process.arch,
      tools
    });
    return;
  }

  if (method === 'POST' && pathname === '/v1/spawn') {
    const contentType = typeof req.headers['content-type'] === 'string'
      ? req.headers['content-type'].trim()
      : '';
    if (!/^application\/json(?:\s*;|$)/i.test(contentType)) {
      sendJson(res, 415, {
        ok: false,
        error: 'Unsupported Media Type: Content-Type must start with application/json'
      });
      return;
    }

    let body;
    try {
      body = await readJsonBody(req);
    } catch (err) {
      sendJson(res, err.status || 400, { ok: false, error: err.message || 'Bad request' });
      return;
    }

    const pluginId = typeof body.pluginId === 'string' && body.pluginId.trim()
      ? body.pluginId.trim()
      : 'unknown';
    const command = body.command;
    const rawArgs = body.args === undefined ? [] : body.args;
    const stdinText = typeof body.stdin === 'string' ? body.stdin : '';

    if (!Array.isArray(rawArgs) || rawArgs.some((a) => typeof a !== 'string')) {
      sendJson(res, 400, { ok: false, error: '"args" must be an array of strings' });
      return;
    }

    const resolved = resolveCommand(command);
    if (!resolved.ok) {
      logLine(`DENY/MISS plugin=${pluginId} cmd=${String(command)} -> ${resolved.status} ${resolved.error}`);
      sendJson(res, resolved.status, {
        ok: false,
        exitCode: resolved.status === 403 ? 126 : 127,
        stdout: '',
        stderr: resolved.error,
        error: resolved.error
      });
      return;
    }

    if (normalizeBasename(resolved.resolved) === 'yt-dlp') {
      const argCheck = validateYtDlpArgs(rawArgs, stdinText);
      if (!argCheck.ok) {
        logLine(`DENY-ARGS plugin=${pluginId} cmd=yt-dlp -> ${argCheck.status} ${argCheck.error}`);
        sendJson(res, argCheck.status, {
          ok: false,
          exitCode: 126,
          stdout: '',
          stderr: argCheck.error,
          error: argCheck.error
        });
        return;
      }
    }

    const startedAt = Date.now();
    const result = await runProcess(resolved.resolved, rawArgs, stdinText);
    const elapsedMs = Date.now() - startedAt;
    logLine(
      `SPAWN plugin=${pluginId} cmd=${path.basename(resolved.resolved)} args=${rawArgs.length} exit=${result.exitCode} ${elapsedMs}ms`
    );

    sendJson(res, 200, result);
    return;
  }

  sendJson(res, 404, { ok: false, error: `Route not found: ${method} ${pathname}` });
});

function printBanner() {
  const lanIps = detectLanIps();
  const primaryLan = lanIps[0];
  const tools = probeInstalledTools();
  const toolsDisplay = tools.length > 0 ? tools.join(', ') : '(none detected — install yt-dlp / ffmpeg)';
  let tokenDisplay;
  if (TOKEN_AUTO_GENERATED) {
    tokenDisplay = 'Enabled (auto-generated mandatory token for non-loopback bind)';
  } else if (BRIDGE_TOKEN) {
    tokenDisplay = `Enabled (Bearer ****${BRIDGE_TOKEN.slice(-4)})`;
  } else {
    tokenDisplay = 'Loopback-only (no token set — set MOLLY_BRIDGE_TOKEN for extra protection)';
  }

  let modeDisplay;
  if (ALLOW_ALL) {
    modeDisplay = 'UNRESTRICTED (MOLLY_ALLOW_ALL=true)';
  } else if (ALLOW_INTERPRETERS) {
    modeDisplay = 'Allowlist + Interpreters (yt-dlp, ffmpeg, ffprobe, librespot, soloist, node, deno, bun, python, bin/*)';
  } else {
    modeDisplay = 'Hardened allowlist (yt-dlp, ffmpeg, ffprobe, librespot, soloist, bin/*)';
  }

  console.log('');
  console.log('================================================================');
  console.log(`  Molly Helper Bridge v${VERSION} (${process.platform}/${process.arch})`);
  console.log('----------------------------------------------------------------');
  console.log(`  Bind      : ${HOST}:${PORT}`);
  if (IS_LOOPBACK_BIND) {
    console.log(`  Local URL : http://${HOST}:${PORT}`);
    console.log('  LAN Mode  : Disabled (loopback default — set HOST=0.0.0.0 to expose on LAN)');
  } else {
    console.log(`  LAN URL   : http://${primaryLan}:${PORT}`);
    console.log(`  Local URL : http://127.0.0.1:${PORT}`);
    if (lanIps.length > 1) {
      console.log(`  Other IPs : ${lanIps.slice(1).map((ip) => `http://${ip}:${PORT}`).join(', ')}`);
    }
  }
  console.log(`  Tools     : ${toolsDisplay}`);
  console.log(`  Auth      : ${tokenDisplay}`);
  if (TOKEN_AUTO_GENERATED) {
    console.log(`  Token     : ${BRIDGE_TOKEN}`);
  }
  console.log(`  Commands  : ${modeDisplay}`);
  console.log('================================================================');
  if (IS_LOOPBACK_BIND) {
    console.log('  Listening on loopback only. To connect from a HarmonyOS device on LAN:');
    console.log('  HOST=0.0.0.0 node server.mjs (a Bearer token will be enforced automatically)');
  } else {
    console.log('  Paste the LAN URL and Bearer Token into Molly Music -> Settings -> Helper Bridge');
  }
  console.log('');
}

server.listen(PORT, HOST, () => {
  printBanner();
});

function shutdown(signal) {
  logLine(`Received ${signal}, shutting down...`);
  server.close(() => {
    process.exit(0);
  });
  setTimeout(() => process.exit(0), 2000).unref();
}

process.on('SIGINT', () => shutdown('SIGINT'));
process.on('SIGTERM', () => shutdown('SIGTERM'));
