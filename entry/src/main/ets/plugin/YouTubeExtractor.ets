/**
 * Virtual yt-dlp / YouTube InnerTube audio extractor for HarmonyOS NEXT sandbox.
 * Intercepts MyGo YouTube Music plugin yt-dlp invocations and resolves direct audio
 * stream URLs via YouTube Music's InnerTube `/youtubei/v1/player` API without needing
 * a native yt-dlp or Python binary.
 * Strict ArkTS compliant.
 */

import { http } from '@kit.NetworkKit';

export interface VirtualExecResult {
  ok: boolean;
  exitCode: number;
  stdout: string;
  stderr: string;
  error: string;
}

export interface ExtractedYouTubeAudio {
  url: string;
  headers: Record<string, string>;
}

interface InnerTubeClientProfile {
  clientName: string;
  clientNameId: string;
  clientVersion: string;
  userAgent: string;
  allowCookie: boolean;
  needsVisitorData?: boolean;
  deviceMake?: string;
  deviceModel?: string;
  osName?: string;
  osVersion?: string;
  androidSdkVersion?: number;
}

interface InnerTubeClientContext {
  clientName: string;
  clientVersion: string;
  hl: string;
  gl: string;
  visitorData?: string;
  deviceMake?: string;
  deviceModel?: string;
  osName?: string;
  osVersion?: string;
  androidSdkVersion?: number;
}

interface InnerTubeContext {
  client: InnerTubeClientContext;
}

interface InnerTubePlayerRequest {
  videoId: string;
  context: InnerTubeContext;
  contentCheckOk: boolean;
  racyCheckOk: boolean;
}

interface InnerTubeVisitorIdRequest {
  context: InnerTubeContext;
}

interface InnerTubeVisitorResponseContext {
  visitorData?: string;
}

interface InnerTubeVisitorIdResponse {
  responseContext?: InnerTubeVisitorResponseContext;
}

interface InnerTubeAudioTrack {
  audioIsDefault?: boolean;
}

interface InnerTubeFormat {
  itag?: number;
  url?: string;
  mimeType?: string;
  bitrate?: number;
  averageBitrate?: number;
  audioQuality?: string;
  audioChannels?: number;
  isDrc?: boolean;
  audioTrack?: InnerTubeAudioTrack;
}

interface InnerTubeStreamingData {
  adaptiveFormats?: InnerTubeFormat[];
  formats?: InnerTubeFormat[];
  hlsManifestUrl?: string;
}

interface InnerTubePlayabilityStatus {
  status?: string;
  reason?: string;
  messages?: string[];
}

interface InnerTubePlayerResponse {
  playabilityStatus?: InnerTubePlayabilityStatus;
  streamingData?: InnerTubeStreamingData;
}

interface YtdlpPrintOutput {
  url: string;
  http_headers: Record<string, string>;
}

interface ClientAttemptOutcome {
  url: string;
  reason: string;
}

interface ExtractionInternalOutcome {
  audio: ExtractedYouTubeAudio | null;
  lastReason: string;
}

const INNERTUBE_PLAYER_URLS: string[] = [
  'https://www.youtube.com/youtubei/v1/player?prettyPrint=false',
  'https://music.youtube.com/youtubei/v1/player?prettyPrint=false'
];
const INNERTUBE_WEB_REMIX_PLAYER_URLS: string[] = [
  'https://music.youtube.com/youtubei/v1/player?prettyPrint=false',
  'https://www.youtube.com/youtubei/v1/player?prettyPrint=false'
];
const INNERTUBE_VISITOR_ID_URL = 'https://music.youtube.com/youtubei/v1/visitor_id?prettyPrint=false';
const VISITOR_DATA_TTL_MS = 30 * 60 * 1000;
let cachedVisitorData = '';
let cachedVisitorDataAt = 0;

const BARE_VIDEO_ID_RE = /^[A-Za-z0-9_-]{11}$/;
const YT_WATCH_RE = /(?:^|\/\/)(?:[A-Za-z0-9-]+\.)?youtube\.com\/watch\?(?:[^#\s]*&)?v=([A-Za-z0-9_-]{11})/i;
const YT_SHORT_PATH_RE = /(?:^|\/\/)(?:[A-Za-z0-9-]+\.)?youtube\.com\/(?:shorts|embed|v)\/([A-Za-z0-9_-]{11})/i;
const YOUTU_BE_RE = /(?:^|\/\/)(?:www\.)?youtu\.be\/([A-Za-z0-9_-]{11})/i;

const YTDLP_VALUE_FLAGS: Set<string> = new Set<string>([
  '-f', '--format', '-S', '--format-sort',
  '-O', '--print', '--print-to-file',
  '-o', '--output', '-P', '--paths',
  '--add-header', '--add-headers', '--user-agent', '--referer',
  '--cookies', '--cookies-from-browser', '--config-location', '--config-locations',
  '--proxy', '--socket-timeout', '--retries', '--extractor-args',
  '--audio-format', '--audio-quality', '--merge-output-format',
  '--js-runtimes', '--remote-components', '--ffmpeg-location', '--cache-dir'
]);

const INNERTUBE_CLIENTS: InnerTubeClientProfile[] = [
  {
    clientName: 'IOS',
    clientNameId: '5',
    clientVersion: '20.10.4',
    userAgent: 'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)',
    allowCookie: false,
    deviceMake: 'Apple',
    deviceModel: 'iPhone16,2',
    osName: 'iPhone',
    osVersion: '18.3.2.22D82'
  },
  {
    clientName: 'ANDROID_VR',
    clientNameId: '28',
    clientVersion: '1.65.10',
    userAgent: 'com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 14; eureka-user Build/UP1A.231005.007.A1) gzip',
    allowCookie: false,
    deviceMake: 'Oculus',
    deviceModel: 'Quest 3',
    osName: 'Android',
    osVersion: '14',
    androidSdkVersion: 34
  },
  {
    clientName: 'ANDROID_VR',
    clientNameId: '28',
    clientVersion: '1.61.48',
    userAgent: 'com.google.android.apps.youtube.vr.oculus/1.61.48 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip',
    allowCookie: false,
    deviceMake: 'Oculus',
    deviceModel: 'Quest 3',
    osName: 'Android',
    osVersion: '12L',
    androidSdkVersion: 32
  },
  {
    clientName: 'VISIONOS',
    clientNameId: '101',
    clientVersion: '1.02',
    userAgent: 'com.google.ios.youtube/1.02 (RealityDevice14,1; U; CPU OS 2_0 like Mac OS X;)',
    allowCookie: false,
    needsVisitorData: true,
    deviceMake: 'Apple',
    deviceModel: 'RealityDevice14,1',
    osName: 'visionOS',
    osVersion: '2.0'
  },
  {
    clientName: 'WEB_REMIX',
    clientNameId: '67',
    clientVersion: '1.20250310.01.00',
    userAgent: 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/133.0.0.0 Safari/537.36',
    allowCookie: true
  }
];

function stripSurroundingQuotes(raw: string): string {
  const s = raw.trim();
  if (s.length >= 2) {
    const first = s.charAt(0);
    const last = s.charAt(s.length - 1);
    if ((first === '"' && last === '"') || (first === '\'' && last === '\'')) {
      return s.substring(1, s.length - 1).trim();
    }
  }
  return s;
}

function extractCookieValueFromHeader(headerText: string): string {
  const trimmed = headerText.trim();
  if (trimmed.length >= 7 && trimmed.substring(0, 7).toLowerCase() === 'cookie:') {
    return trimmed.substring(7).trim();
  }
  return '';
}

function parseAddHeaderTokensFromLine(line: string): string[] {
  const values: string[] = [];
  const lower = line.toLowerCase();
  const len = line.length;
  let pos = 0;

  while (pos < len) {
    const idx = lower.indexOf('--add-header', pos);
    if (idx < 0) {
      break;
    }
    let afterFlag = idx + '--add-header'.length;
    if (afterFlag < len && lower.charAt(afterFlag) === 's') {
      afterFlag++;
    }
    if (afterFlag >= len) {
      break;
    }
    const sep = line.charAt(afterFlag);
    if (sep !== ' ' && sep !== '\t' && sep !== '=') {
      pos = afterFlag;
      continue;
    }

    let cursor = afterFlag + 1;
    while (cursor < len && (line.charAt(cursor) === ' ' || line.charAt(cursor) === '\t')) {
      cursor++;
    }
    if (cursor >= len) {
      break;
    }

    const firstChar = line.charAt(cursor);
    if (firstChar === '"' || firstChar === '\'') {
      const quote = firstChar;
      cursor++;
      const chars: string[] = [];
      while (cursor < len) {
        const ch = line.charAt(cursor);
        if (ch === '\\' && cursor + 1 < len) {
          chars.push(line.charAt(cursor + 1));
          cursor += 2;
          continue;
        }
        if (ch === quote) {
          cursor++;
          break;
        }
        chars.push(ch);
        cursor++;
      }
      values.push(chars.join(''));
      pos = cursor;
    } else {
      const nextFlagIdx = line.indexOf(' --', cursor);
      const end = nextFlagIdx >= 0 ? nextFlagIdx : len;
      values.push(line.substring(cursor, end).trim());
      pos = end;
    }
  }
  return values;
}

function extractCookieFromArgs(args: string[]): string {
  for (let i = 0; i < args.length; i++) {
    const arg = args[i].trim();
    const lower = arg.toLowerCase();
    if ((lower === '--add-headers' || lower === '--add-header') && i + 1 < args.length) {
      const val = extractCookieValueFromHeader(stripSurroundingQuotes(args[i + 1]));
      if (val.length > 0) {
        return val;
      }
      i++;
      continue;
    }
    if (lower.startsWith('--add-headers=') || lower.startsWith('--add-header=')) {
      const eqIdx = arg.indexOf('=');
      const val = extractCookieValueFromHeader(stripSurroundingQuotes(arg.substring(eqIdx + 1)));
      if (val.length > 0) {
        return val;
      }
    }
  }
  return '';
}

function formatBitrate(fmt: InnerTubeFormat): number {
  if (typeof fmt.averageBitrate === 'number' && fmt.averageBitrate > 0) {
    return fmt.averageBitrate;
  }
  if (typeof fmt.bitrate === 'number' && fmt.bitrate > 0) {
    return fmt.bitrate;
  }
  return 0;
}

function selectBestAudioUrl(streamingData: InnerTubeStreamingData | undefined): string {
  if (streamingData === undefined) {
    return '';
  }

  let bestAacMp4Url = '';
  let bestAacMp4Bitrate = -1;

  let bestMp4Url = '';
  let bestMp4Bitrate = -1;

  let bestWebmUrl = '';
  let bestWebmBitrate = -1;

  let bestOtherUrl = '';
  let bestOtherBitrate = -1;

  const adaptive = streamingData.adaptiveFormats;
  if (Array.isArray(adaptive)) {
    for (let i = 0; i < adaptive.length; i++) {
      const fmt = adaptive[i];
      if (!fmt || typeof fmt !== 'object') {
        continue;
      }
      if (fmt.isDrc === true) {
        continue;
      }
      if (fmt.audioTrack !== undefined && fmt.audioTrack !== null && fmt.audioTrack.audioIsDefault === false) {
        continue;
      }
      const url = typeof fmt.url === 'string' ? fmt.url.trim() : '';
      if (url.length === 0) {
        continue;
      }
      const mime = typeof fmt.mimeType === 'string' ? fmt.mimeType.toLowerCase() : '';
      if (!mime.startsWith('audio/')) {
        continue;
      }
      const bitrate = formatBitrate(fmt);
      if (mime.startsWith('audio/mp4')) {
        if (mime.indexOf('mp4a') >= 0 || mime.indexOf('codecs=') < 0) {
          if (bitrate > bestAacMp4Bitrate) {
            bestAacMp4Bitrate = bitrate;
            bestAacMp4Url = url;
          }
        } else if (bitrate > bestMp4Bitrate) {
          bestMp4Bitrate = bitrate;
          bestMp4Url = url;
        }
      } else if (mime.startsWith('audio/webm')) {
        if (bitrate > bestWebmBitrate) {
          bestWebmBitrate = bitrate;
          bestWebmUrl = url;
        }
      } else if (bitrate > bestOtherBitrate) {
        bestOtherBitrate = bitrate;
        bestOtherUrl = url;
      }
    }
  }

  if (bestAacMp4Url.length > 0) {
    return bestAacMp4Url;
  }
  if (bestMp4Url.length > 0) {
    return bestMp4Url;
  }
  if (bestWebmUrl.length > 0) {
    return bestWebmUrl;
  }
  if (bestOtherUrl.length > 0) {
    return bestOtherUrl;
  }

  if (typeof streamingData.hlsManifestUrl === 'string' && streamingData.hlsManifestUrl.trim().length > 0) {
    return streamingData.hlsManifestUrl.trim();
  }

  // Last-resort fallback to muxed formats with a direct URL
  const muxed = streamingData.formats;
  if (Array.isArray(muxed)) {
    let bestMuxedUrl = '';
    let bestMuxedBitrate = -1;
    for (let i = 0; i < muxed.length; i++) {
      const fmt = muxed[i];
      if (!fmt || typeof fmt !== 'object') {
        continue;
      }
      if (fmt.isDrc === true) {
        continue;
      }
      if (fmt.audioTrack !== undefined && fmt.audioTrack !== null && fmt.audioTrack.audioIsDefault === false) {
        continue;
      }
      const url = typeof fmt.url === 'string' ? fmt.url.trim() : '';
      if (url.length === 0) {
        continue;
      }
      const bitrate = formatBitrate(fmt);
      if (bitrate > bestMuxedBitrate) {
        bestMuxedBitrate = bitrate;
        bestMuxedUrl = url;
      }
    }
    if (bestMuxedUrl.length > 0) {
      return bestMuxedUrl;
    }
  }

  return '';
}

function extractPlayabilityReason(status: InnerTubePlayabilityStatus | undefined): string {
  if (status === undefined) {
    return '';
  }
  if (typeof status.reason === 'string' && status.reason.trim().length > 0) {
    return status.reason.trim();
  }
  if (Array.isArray(status.messages)) {
    for (let i = 0; i < status.messages.length; i++) {
      const msg = status.messages[i];
      if (typeof msg === 'string' && msg.trim().length > 0) {
        return msg.trim();
      }
    }
  }
  if (typeof status.status === 'string' && status.status.trim().length > 0 && status.status !== 'OK') {
    return status.status.trim();
  }
  return '';
}

function buildClientContext(profile: InnerTubeClientProfile, visitorData: string): InnerTubeClientContext {
  const clientCtx: InnerTubeClientContext = {
    clientName: profile.clientName,
    clientVersion: profile.clientVersion,
    hl: 'en',
    gl: 'US'
  };
  if (visitorData.length > 0) {
    clientCtx.visitorData = visitorData;
  }
  if (profile.deviceMake !== undefined) {
    clientCtx.deviceMake = profile.deviceMake;
  }
  if (profile.deviceModel !== undefined) {
    clientCtx.deviceModel = profile.deviceModel;
  }
  if (profile.osName !== undefined) {
    clientCtx.osName = profile.osName;
  }
  if (profile.osVersion !== undefined) {
    clientCtx.osVersion = profile.osVersion;
  }
  if (profile.androidSdkVersion !== undefined) {
    clientCtx.androidSdkVersion = profile.androidSdkVersion;
  }
  return clientCtx;
}

function buildPlayerRequestPayload(
  videoId: string,
  profile: InnerTubeClientProfile,
  visitorData: string
): InnerTubePlayerRequest {
  const ctx: InnerTubeContext = {
    client: buildClientContext(profile, visitorData)
  };
  return {
    videoId,
    context: ctx,
    contentCheckOk: true,
    racyCheckOk: true
  };
}

async function fetchVisitorData(profile: InnerTubeClientProfile): Promise<string> {
  const now = Date.now();
  if (cachedVisitorData.length > 0 && now - cachedVisitorDataAt < VISITOR_DATA_TTL_MS) {
    return cachedVisitorData;
  }
  const req = http.createHttp();
  try {
    const headers: Record<string, string> = {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'User-Agent': profile.userAgent,
      'X-YouTube-Client-Name': profile.clientNameId,
      'X-YouTube-Client-Version': profile.clientVersion
    };
    const payload: InnerTubeVisitorIdRequest = {
      context: {
        client: buildClientContext(profile, '')
      }
    };
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.POST,
      header: headers,
      extraData: JSON.stringify(payload),
      expectDataType: http.HttpDataType.STRING,
      usingCache: false,
      connectTimeout: 10000,
      readTimeout: 12000,
      maxLimit: 2 * 1024 * 1024
    };
    const resp = await req.request(INNERTUBE_VISITOR_ID_URL, options);
    const statusCode = Number(resp.responseCode);
    const body = typeof resp.result === 'string' ? resp.result : '';
    if (statusCode >= 200 && statusCode < 300 && body.length > 0) {
      const parsed = JSON.parse(body) as InnerTubeVisitorIdResponse;
      const vd = parsed.responseContext && typeof parsed.responseContext.visitorData === 'string'
        ? parsed.responseContext.visitorData.trim()
        : '';
      if (vd.length > 0) {
        cachedVisitorData = vd;
        cachedVisitorDataAt = Date.now();
        return vd;
      }
    }
  } catch (_) {
    // Best-effort visitorData lookup
  } finally {
    try {
      req.destroy();
    } catch (_) {
      // Ignore destroy error
    }
  }
  return '';
}

async function queryInnerTubeEndpoint(
  endpointUrl: string,
  videoId: string,
  profile: InnerTubeClientProfile,
  cookie: string,
  visitorData: string
): Promise<ClientAttemptOutcome> {
  const req = http.createHttp();
  try {
    const headers: Record<string, string> = {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'User-Agent': profile.userAgent,
      'X-YouTube-Client-Name': profile.clientNameId,
      'X-YouTube-Client-Version': profile.clientVersion
    };
    if (visitorData.length > 0) {
      headers['X-Goog-Visitor-Id'] = visitorData;
    }
    if (profile.clientName === 'WEB_REMIX') {
      headers['Origin'] = 'https://music.youtube.com';
      headers['X-Origin'] = 'https://music.youtube.com';
      headers['Referer'] = 'https://music.youtube.com/';
    }
    if (profile.allowCookie && cookie.length > 0) {
      headers['Cookie'] = cookie;
    }

    const payload = buildPlayerRequestPayload(videoId, profile, visitorData);
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.POST,
      header: headers,
      extraData: JSON.stringify(payload),
      expectDataType: http.HttpDataType.STRING,
      usingCache: false,
      connectTimeout: 12000,
      readTimeout: 20000,
      maxLimit: 10 * 1024 * 1024
    };

    const resp = await req.request(endpointUrl, options);
    const statusCode = Number(resp.responseCode);
    const body = typeof resp.result === 'string' ? resp.result : '';
    if (statusCode < 200 || statusCode >= 300) {
      return { url: '', reason: `${profile.clientName} HTTP ${statusCode}` };
    }
    if (body.length === 0) {
      return { url: '', reason: `${profile.clientName} returned empty response` };
    }

    const parsed = JSON.parse(body) as InnerTubePlayerResponse;
    const bestUrl = selectBestAudioUrl(parsed.streamingData);
    if (bestUrl.length > 0) {
      return { url: bestUrl, reason: '' };
    }

    const reason = extractPlayabilityReason(parsed.playabilityStatus);
    return {
      url: '',
      reason: reason.length > 0 ? reason : `${profile.clientName} returned no direct audio stream`
    };
  } catch (e) {
    const msg = e instanceof Error ? e.message : String(e);
    return { url: '', reason: `${profile.clientName} request failed: ${msg}` };
  } finally {
    try {
      req.destroy();
    } catch (_) {
      // Ignore destroy error
    }
  }
}

async function queryInnerTubeClient(
  videoId: string,
  profile: InnerTubeClientProfile,
  cookie: string
): Promise<ClientAttemptOutcome> {
  let visitorData = '';
  if (profile.needsVisitorData === true) {
    visitorData = await fetchVisitorData(profile);
  }
  const endpoints = profile.clientName === 'WEB_REMIX'
    ? INNERTUBE_WEB_REMIX_PLAYER_URLS
    : INNERTUBE_PLAYER_URLS;

  let lastReason = '';
  for (let i = 0; i < endpoints.length; i++) {
    const outcome = await queryInnerTubeEndpoint(endpoints[i], videoId, profile, cookie, visitorData);
    if (outcome.url.length > 0) {
      return outcome;
    }
    if (outcome.reason.length > 0) {
      lastReason = outcome.reason;
    }
  }
  return { url: '', reason: lastReason };
}

async function extractAudioInternal(videoId: string, cookie: string): Promise<ExtractionInternalOutcome> {
  let lastReason = '';
  for (let i = 0; i < INNERTUBE_CLIENTS.length; i++) {
    const profile = INNERTUBE_CLIENTS[i];
    const outcome = await queryInnerTubeClient(videoId, profile, cookie);
    if (outcome.url.length > 0) {
      const headers: Record<string, string> = {
        'User-Agent': profile.userAgent
      };
      return {
        audio: {
          url: outcome.url,
          headers
        },
        lastReason: ''
      };
    }
    if (outcome.reason.length > 0) {
      lastReason = outcome.reason;
    }
  }
  return {
    audio: null,
    lastReason
  };
}

export class YouTubeExtractor {
  static extractVideoId(args: string[]): string {
    // First pass: check explicit YouTube URLs across all arguments
    for (let i = 0; i < args.length; i++) {
      const candidate = stripSurroundingQuotes(args[i]);
      if (candidate.length === 0) {
        continue;
      }
      const watchMatch = YT_WATCH_RE.exec(candidate);
      if (watchMatch !== null && watchMatch.length > 1) {
        return watchMatch[1];
      }
      const shortUrlMatch = YOUTU_BE_RE.exec(candidate);
      if (shortUrlMatch !== null && shortUrlMatch.length > 1) {
        return shortUrlMatch[1];
      }
      const shortPathMatch = YT_SHORT_PATH_RE.exec(candidate);
      if (shortPathMatch !== null && shortPathMatch.length > 1) {
        return shortPathMatch[1];
      }
    }

    // Second pass: look for a bare 11-char positional video ID, skipping flag values
    for (let i = 0; i < args.length; i++) {
      const raw = args[i].trim();
      if (raw.length === 0) {
        continue;
      }
      if (raw.startsWith('-')) {
        if (YTDLP_VALUE_FLAGS.has(raw.toLowerCase())) {
          i++;
        }
        continue;
      }
      const candidate = stripSurroundingQuotes(raw);
      if (BARE_VIDEO_ID_RE.test(candidate)) {
        return candidate;
      }
    }

    return '';
  }

  static parseCookieFromStdin(stdin: string): string {
    if (stdin.length === 0) {
      return '';
    }
    const lines = stdin.split(/\r?\n/);
    for (let i = 0; i < lines.length; i++) {
      const line = lines[i].trim();
      if (line.length === 0) {
        continue;
      }
      const headerTokens = parseAddHeaderTokensFromLine(line);
      for (let t = 0; t < headerTokens.length; t++) {
        const cookieVal = extractCookieValueFromHeader(headerTokens[t]);
        if (cookieVal.length > 0) {
          return cookieVal;
        }
      }
    }

    // Fallback: standalone Cookie: header line
    for (let i = 0; i < lines.length; i++) {
      const cookieVal = extractCookieValueFromHeader(lines[i]);
      if (cookieVal.length > 0) {
        return cookieVal;
      }
    }

    return '';
  }

  static async extractDirectAudio(videoId: string): Promise<ExtractedYouTubeAudio | null> {
    const trimmed = videoId.trim();
    if (trimmed.length === 0) {
      return null;
    }
    const resolvedId = BARE_VIDEO_ID_RE.test(trimmed)
      ? trimmed
      : YouTubeExtractor.extractVideoId([trimmed]);
    if (resolvedId.length === 0) {
      return null;
    }
    const res = await extractAudioInternal(resolvedId, '');
    return res.audio;
  }

  static async runVirtualYtdlp(args: string[], stdin: string): Promise<VirtualExecResult> {
    const videoId = YouTubeExtractor.extractVideoId(args);
    if (videoId.length === 0) {
      return {
        ok: false,
        exitCode: 1,
        stdout: '',
        stderr: 'ERROR: No YouTube video ID found',
        error: 'No YouTube video ID found'
      };
    }

    let cookie = YouTubeExtractor.parseCookieFromStdin(stdin);
    if (cookie.length === 0) {
      cookie = extractCookieFromArgs(args);
    }

    let hasPrintFlag = false;
    let hasGetUrlFlag = false;
    for (let i = 0; i < args.length; i++) {
      const flag = args[i].trim();
      if (flag === '--print' || flag === '-O' || flag.startsWith('--print=')) {
        hasPrintFlag = true;
      } else if (flag === '--get-url' || flag === '-g') {
        hasGetUrlFlag = true;
      }
    }

    const res = await extractAudioInternal(videoId, cookie);
    if (res.audio !== null) {
      let outLine: string;
      if (hasGetUrlFlag && !hasPrintFlag) {
        outLine = res.audio.url;
      } else {
        const outObj: YtdlpPrintOutput = {
          url: res.audio.url,
          http_headers: res.audio.headers
        };
        outLine = JSON.stringify(outObj);
      }
      return {
        ok: true,
        exitCode: 0,
        stdout: `${outLine}\n`,
        stderr: '',
        error: ''
      };
    }

    const reason = res.lastReason.length > 0 ? res.lastReason : 'Unable to extract playable YouTube audio stream';
    return {
      ok: false,
      exitCode: 1,
      stdout: '',
      stderr: `ERROR: ${reason}`,
      error: reason
    };
  }
}
