#!/usr/bin/env node
/**
 * CalVer (https://calver.org/) version bumper for Molly Music (HarmonyOS NEXT).
 *
 * Scheme:
 *   - versionName : YYYY.0M.0D.MICRO  (e.g. 2026.12.29.1 -> 2026.12.29.2 -> 2026.12.30.1)
 *   - versionCode : YYMMDDNN          (strictly monotonic positive int <= 2147483647, e.g. 26122901)
 *   - oh-package  : YYYY.M.D          (3-part ohpm-compatible CalVer for libmolly_jsvm)
 *
 * Usage:
 *   node scripts/bump_calver.mjs            # Bump to today's next CalVer micro release
 *   node scripts/bump_calver.mjs --dry-run  # Preview next version without writing files
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const dryRun = process.argv.includes('--dry-run');

const appJsonPath = path.join(root, 'AppScope/app.json5');
const napiPkgPath = path.join(root, 'entry/src/main/cpp/types/libmolly_jsvm/oh-package.json5');
const appVersionEtsPath = path.join(root, 'entry/src/main/ets/common/AppVersion.ets');

const appJsonRaw = fs.readFileSync(appJsonPath, 'utf8');
const curNameMatch = /"versionName"\s*:\s*"([^"]+)"/.exec(appJsonRaw);
const curCodeMatch = /"versionCode"\s*:\s*(\d+)/.exec(appJsonRaw);
const curName = curNameMatch ? curNameMatch[1] : '';
const curCode = curCodeMatch ? Number(curCodeMatch[1]) : 0;

const now = new Date();
const yyyy = String(now.getFullYear());
const yy = yyyy.slice(-2);
const mm = String(now.getMonth() + 1).padStart(2, '0');
const dd = String(now.getDate()).padStart(2, '0');
const todayPrefix = `${yyyy}.${mm}.${dd}`;

let nextMicro = 1;
const calverMatch = /^(\d{4}\.\d{2}\.\d{2})\.(\d+)$/.exec(curName);
if (calverMatch && calverMatch[1] === todayPrefix) {
  nextMicro = Number(calverMatch[2]) + 1;
}
if (nextMicro > 99) {
  throw new Error(`CalVer daily micro limit (99) exceeded for ${todayPrefix}`);
}

const nextVersionName = `${todayPrefix}.${nextMicro}`;
const baseCode = Number(`${yy}${mm}${dd}${String(nextMicro).padStart(2, '0')}`);
const nextVersionCode = baseCode > curCode ? baseCode : curCode + 1;
const nextOhpmVersion = `${yyyy}.${Number(mm)}.${Number(dd)}`;

if (dryRun) {
  console.log(JSON.stringify({
    previous: { versionName: curName, versionCode: curCode },
    next: { versionName: nextVersionName, versionCode: nextVersionCode, ohpmVersion: nextOhpmVersion }
  }, null, 2));
  process.exit(0);
}

// 1. Update AppScope/app.json5
const updatedAppJson = appJsonRaw
  .replace(/"versionCode"\s*:\s*\d+/, `"versionCode": ${nextVersionCode}`)
  .replace(/"versionName"\s*:\s*"[^"]+"/, `"versionName": "${nextVersionName}"`);
fs.writeFileSync(appJsonPath, updatedAppJson, 'utf8');

// 2. Update entry/src/main/cpp/types/libmolly_jsvm/oh-package.json5
if (fs.existsSync(napiPkgPath)) {
  const napiRaw = fs.readFileSync(napiPkgPath, 'utf8');
  const updatedNapi = napiRaw.replace(/"version"\s*:\s*"[^"]+"/, `"version": "${nextOhpmVersion}"`);
  fs.writeFileSync(napiPkgPath, updatedNapi, 'utf8');
}

// 3. Update entry/src/main/ets/common/AppVersion.ets
const etsContent = [
  '/**',
  ' * Single source of truth for Molly Music\'s CalVer release version (https://calver.org/).',
  ' * Format: YYYY.0M.0D.MICRO (versionCode: YYMMDDNN).',
  ' * Managed automatically by `node scripts/bump_calver.mjs`.',
  ' */',
  `export const APP_VERSION_NAME: string = '${nextVersionName}';`,
  `export const APP_VERSION_CODE: number = ${nextVersionCode};`,
  ''
].join('\n');
fs.writeFileSync(appVersionEtsPath, etsContent, 'utf8');

console.log(`CalVer bumped: ${curName} (${curCode}) -> ${nextVersionName} (${nextVersionCode})`);
