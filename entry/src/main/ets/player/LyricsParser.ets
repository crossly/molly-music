import {
  LyricLineData,
  LyricsData,
  ParsedLyricLine,
  ParsedLyricWord,
  ParsedLyrics,
  QuietSpan
} from '../model/MusicModels';

interface RawLrcLine {
  atMs: number;
  text: string;
}

interface RawLrcResult {
  lines: RawLrcLine[];
  endMarkers: number[];
}

const DEFAULT_LINE_SPAN_MS: number = 6000;
const TRANSLATION_MATCH_WINDOW_MS: number = 1500;
const QUIET_SPAN_MIN_MS: number = 8000;
const WORD_SPREAD_RATIO: number = 0.85;
const MAX_LYRICS_TEXT_LEN: number = 512 * 1024;
const MAX_LYRICS_LINES: number = 5000;

const JAPANESE_KANA_RE: RegExp = /[\u3040-\u309F\u30A0-\u30FF]/;
const TIMESTAMP_RE: RegExp = /\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]/g;
const OFFSET_TAG_RE: RegExp = /^\s*\[offset\s*:\s*([+-]?\d+)\s*\]\s*$/i;
const INLINE_WORD_TS_RE: RegExp = /<\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?>/g;
const CREDIT_LINE_RE: RegExp =
  /^\s*(作词|作曲|编曲|词|曲|词曲|演唱|歌手|制作人|制作|监制|混音|母带|和声|和音|录音|吉他|贝斯|鼓|弦乐|钢琴|键盘|策划|统筹|出品|发行|OP|SP|Lyricist|Lyrics|Composer|Composed by|Arranger|Arranged by|Producer|Produced by|Mixed by|Mastered by|Vocal|Written by)\s*[:：]/i;

export function createEmptyParsedLyrics(): ParsedLyrics {
  return {
    lines: [],
    quiets: [],
    lang: ''
  };
}

function isCjkCodePoint(code: number): boolean {
  // CJK Unified Ideographs + Extension A + Compatibility
  if ((code >= 0x4E00 && code <= 0x9FFF) ||
      (code >= 0x3400 && code <= 0x4DBF) ||
      (code >= 0xF900 && code <= 0xFAFF)) {
    return true;
  }
  // Hiragana & Katakana
  if ((code >= 0x3040 && code <= 0x309F) ||
      (code >= 0x30A0 && code <= 0x30FF) ||
      (code >= 0x31F0 && code <= 0x31FF)) {
    return true;
  }
  // Hangul Syllables & Jamo
  if ((code >= 0xAC00 && code <= 0xD7AF) ||
      (code >= 0x1100 && code <= 0x11FF)) {
    return true;
  }
  return false;
}

function isWhitespaceCodePoint(code: number): boolean {
  return code === 0x20 || code === 0x09 || code === 0x0A || code === 0x0D || code === 0x3000;
}

function parseFractionToMs(frac: string | undefined): number {
  if (!frac || frac.length === 0) {
    return 0;
  }
  const n = Number.parseInt(frac, 10);
  if (!Number.isFinite(n) || n < 0) {
    return 0;
  }
  if (frac.length === 1) {
    return n * 100;
  }
  if (frac.length === 2) {
    return n * 10;
  }
  return n;
}

function parseRawLrcWithMarkers(lrcText: string | undefined): RawLrcResult {
  if (!lrcText || lrcText.length === 0 || lrcText.length > MAX_LYRICS_TEXT_LEN) {
    return { lines: [], endMarkers: [] };
  }
  const out: RawLrcLine[] = [];
  const endMarkers: number[] = [];
  let offsetMs = 0;
  const rawLines = lrcText.split(/\r?\n/);
  const scanLimit = Math.min(rawLines.length, MAX_LYRICS_LINES * 2);

  // First pass: check for [offset:±ms] metadata tag
  for (let i = 0; i < scanLimit; i++) {
    const offsetMatch = OFFSET_TAG_RE.exec(rawLines[i]);
    if (offsetMatch !== null) {
      const parsedOffset = Number.parseInt(offsetMatch[1], 10);
      if (Number.isFinite(parsedOffset)) {
        offsetMs = parsedOffset;
      }
      break;
    }
  }

  for (let i = 0; i < scanLimit && out.length < MAX_LYRICS_LINES; i++) {
    const line = rawLines[i];
    if (!line || line.length === 0) {
      continue;
    }
    const timestamps: number[] = [];
    TIMESTAMP_RE.lastIndex = 0;
    let match: RegExpExecArray | null = TIMESTAMP_RE.exec(line);
    let lastEnd = 0;
    while (match !== null) {
      const min = Number.parseInt(match[1], 10);
      const sec = Number.parseInt(match[2], 10);
      const ms = parseFractionToMs(match[3]);
      if (Number.isFinite(min) && Number.isFinite(sec)) {
        const shifted = min * 60000 + sec * 1000 + ms - offsetMs;
        timestamps.push(shifted > 0 ? shifted : 0);
      }
      lastEnd = match.index + match[0].length;
      match = TIMESTAMP_RE.exec(line);
    }
    if (timestamps.length === 0) {
      continue;
    }
    const text = line
      .substring(lastEnd)
      .replace(/\[[^\]]*\]/g, '')
      .replace(INLINE_WORD_TS_RE, '')
      .trim();
    if (text.length === 0) {
      // Empty timestamped line acts as an explicit end-of-phrase marker
      for (let t = 0; t < timestamps.length; t++) {
        endMarkers.push(timestamps[t]);
      }
      continue;
    }
    for (let t = 0; t < timestamps.length; t++) {
      out.push({
        atMs: timestamps[t],
        text: text
      });
    }
  }
  out.sort((a: RawLrcLine, b: RawLrcLine): number => a.atMs - b.atMs);
  endMarkers.sort((a: number, b: number): number => a - b);
  return { lines: out, endMarkers: endMarkers };
}

function parseRawLrc(lrcText: string | undefined): RawLrcLine[] {
  return parseRawLrcWithMarkers(lrcText).lines;
}

function tokenizeLineText(text: string): string[] {
  const tokens: string[] = [];
  let buf = '';
  for (let i = 0; i < text.length; i++) {
    const ch = text.charAt(i);
    const code = text.charCodeAt(i);
    if (isCjkCodePoint(code)) {
      if (buf.length > 0) {
        tokens.push(buf);
        buf = '';
      }
      tokens.push(ch);
    } else if (isWhitespaceCodePoint(code)) {
      if (buf.length > 0) {
        tokens.push(buf + ch);
        buf = '';
      } else if (tokens.length > 0) {
        tokens[tokens.length - 1] = tokens[tokens.length - 1] + ch;
      }
    } else {
      buf += ch;
    }
  }
  if (buf.length > 0) {
    tokens.push(buf);
  }
  return tokens;
}

export function spreadWords(text: string, startMs: number, endMs: number): ParsedLyricWord[] {
  const trimmed = text.trim();
  if (trimmed.length === 0) {
    return [];
  }
  const tokens = tokenizeLineText(trimmed);
  if (tokens.length === 0) {
    return [];
  }
  const span = Math.max(200, endMs - startMs);
  const activeSpan = span * WORD_SPREAD_RATIO;
  const weights: number[] = [];
  let totalWeight = 0;
  for (let i = 0; i < tokens.length; i++) {
    const clean = tokens[i].trim();
    const w = clean.length > 0 ? clean.length : 1;
    weights.push(w);
    totalWeight += w;
  }
  if (totalWeight <= 0) {
    totalWeight = tokens.length;
  }
  const words: ParsedLyricWord[] = [];
  let cursor = startMs;
  for (let i = 0; i < tokens.length; i++) {
    const wSpan = activeSpan * (weights[i] / totalWeight);
    const wStart = Math.round(cursor);
    cursor += wSpan;
    const wEnd = i === tokens.length - 1 ? Math.round(startMs + activeSpan) : Math.round(cursor);
    words.push({
      text: tokens[i],
      startMs: wStart,
      endMs: Math.max(wStart + 1, wEnd)
    });
  }
  return words;
}

function isCreditLine(text: string): boolean {
  const trimmed = text.trim();
  if (trimmed.length === 0) {
    return true;
  }
  return CREDIT_LINE_RE.test(trimmed);
}

export function findQuietSpans(lines: ParsedLyricLine[], trackDurationMs: number): QuietSpan[] {
  const safeDurationMs = Number.isFinite(trackDurationMs) && trackDurationMs > 0 ? trackDurationMs : 0;
  const sung: ParsedLyricLine[] = [];
  for (let i = 0; i < lines.length; i++) {
    if (!isCreditLine(lines[i].text)) {
      sung.push(lines[i]);
    }
  }
  if (sung.length === 0) {
    return [];
  }
  const quiets: QuietSpan[] = [];
  // Intro instrumental
  if (sung[0].atMs >= QUIET_SPAN_MIN_MS) {
    quiets.push({ fromMs: 0, toMs: sung[0].atMs });
  }
  // Interludes between sung lines (track running max endMs to handle overlapping vocals cleanly)
  let maxEndSoFar = Math.max(sung[0].atMs, sung[0].endMs);
  for (let i = 0; i < sung.length - 1; i++) {
    const curEnd = Math.max(sung[i].atMs, sung[i].endMs);
    if (curEnd > maxEndSoFar) {
      maxEndSoFar = curEnd;
    }
    const gapEnd = sung[i + 1].atMs;
    if (gapEnd - maxEndSoFar >= QUIET_SPAN_MIN_MS) {
      quiets.push({ fromMs: maxEndSoFar, toMs: gapEnd });
    }
  }
  // Outro instrumental
  const last = sung[sung.length - 1];
  const lastEnd = Math.max(last.atMs, last.endMs);
  if (lastEnd > maxEndSoFar) {
    maxEndSoFar = lastEnd;
  }
  if (safeDurationMs > 0 && safeDurationMs - maxEndSoFar >= QUIET_SPAN_MIN_MS) {
    quiets.push({ fromMs: maxEndSoFar, toMs: safeDurationMs });
  }
  return quiets;
}

function buildLineFromStructured(item: LyricLineData): ParsedLyricLine | null {
  if (!item || typeof item !== 'object') {
    return null;
  }
  const words: ParsedLyricWord[] = [];
  let text = typeof item.text === 'string' ? item.text.trim() : '';
  let lineStart = typeof item.start === 'number' && Number.isFinite(item.start)
    ? Math.max(0, Math.round(item.start))
    : -1;
  const rawLineEnd = typeof item.end === 'number' && Number.isFinite(item.end)
    ? Math.max(0, Math.round(item.end))
    : 0;

  let maxWordEnd = 0;
  if (item.words && item.words.length > 0) {
    let joined = '';
    for (let i = 0; i < item.words.length; i++) {
      const w = item.words[i];
      if (!w || typeof w !== 'object' || typeof w.text !== 'string') {
        continue;
      }
      const wStart = typeof w.start === 'number' && Number.isFinite(w.start)
        ? Math.max(0, Math.round(w.start))
        : (lineStart >= 0 ? lineStart : 0);
      if (lineStart < 0) {
        lineStart = wStart;
      }
      let wEnd = typeof w.end === 'number' && Number.isFinite(w.end)
        ? Math.round(w.end)
        : 0;
      if (wEnd <= wStart) {
        // Infer word end from next valid word's start, or line end, or sensible fallback
        let inferredEnd = 0;
        for (let k = i + 1; k < item.words.length; k++) {
          const nw = item.words[k];
          if (nw && typeof nw.start === 'number' && Number.isFinite(nw.start) && Math.round(nw.start) > wStart) {
            inferredEnd = Math.round(nw.start);
            break;
          }
        }
        if (inferredEnd > wStart) {
          wEnd = inferredEnd;
        } else if (rawLineEnd > wStart) {
          wEnd = rawLineEnd;
        } else {
          wEnd = wStart + 250;
        }
      }
      if (wEnd > maxWordEnd) {
        maxWordEnd = wEnd;
      }
      joined += w.text;
      words.push({
        text: w.text,
        startMs: wStart,
        endMs: wEnd
      });
    }
    if (text.length === 0) {
      text = joined.trim();
    }
  }
  if (lineStart < 0 || (text.length === 0 && words.length === 0)) {
    return null;
  }
  let endMs = rawLineEnd > lineStart ? rawLineEnd : 0;
  if (endMs <= lineStart && maxWordEnd > lineStart) {
    endMs = maxWordEnd;
  }
  return {
    atMs: lineStart,
    endMs: endMs,
    text: text,
    translation: typeof item.translation === 'string' ? item.translation.trim() : '',
    words: words
  };
}

function attachTranslations(lines: ParsedLyricLine[], translationLrc: string | undefined): void {
  if (lines.length === 0 || !translationLrc || translationLrc.length === 0) {
    return;
  }
  const transLines = parseRawLrc(translationLrc);
  if (transLines.length === 0) {
    return;
  }
  // Both `lines` and `transLines` are sorted ascending by `atMs`: O(N + M) two-pointer match
  let j = 0;
  let lastGroupStart = 0;
  for (let i = 0; i < transLines.length; i++) {
    const tLine = transLines[i];
    while (j < lines.length && lines[j].atMs < tLine.atMs) {
      if (j === 0 || lines[j].atMs !== lines[j - 1].atMs) {
        lastGroupStart = j;
      }
      j++;
    }
    let bestIdx = -1;
    let bestDiff = TRANSLATION_MATCH_WINDOW_MS + 1;
    if (j > 0) {
      const leftDiff = Math.abs(lines[lastGroupStart].atMs - tLine.atMs);
      if (leftDiff <= TRANSLATION_MATCH_WINDOW_MS && leftDiff < bestDiff) {
        bestDiff = leftDiff;
        bestIdx = lastGroupStart;
      }
    }
    if (j < lines.length) {
      const rightDiff = Math.abs(lines[j].atMs - tLine.atMs);
      if (rightDiff <= TRANSLATION_MATCH_WINDOW_MS && rightDiff < bestDiff) {
        bestDiff = rightDiff;
        bestIdx = j;
      }
    }
    if (bestIdx >= 0 && lines[bestIdx].translation.length === 0) {
      lines[bestIdx].translation = tLine.text;
    }
  }
}

export function parseLyrics(data: LyricsData | null | undefined, trackDurationMs: number): ParsedLyrics {
  if (!data) {
    return createEmptyParsedLyrics();
  }

  const safeDurationMs = Number.isFinite(trackDurationMs) && trackDurationMs > 0
    ? Math.round(trackDurationMs)
    : 0;

  let endMarkers: number[] = [];
  const rawLines: ParsedLyricLine[] = [];
  if (data.lines && data.lines.length > 0) {
    const limit = Math.min(data.lines.length, MAX_LYRICS_LINES);
    for (let i = 0; i < limit; i++) {
      const built = buildLineFromStructured(data.lines[i]);
      if (built !== null) {
        rawLines.push(built);
      }
    }
  } else if (data.lrc && data.lrc.length > 0) {
    const raw = parseRawLrcWithMarkers(data.lrc);
    endMarkers = raw.endMarkers;
    for (let i = 0; i < raw.lines.length; i++) {
      rawLines.push({
        atMs: raw.lines[i].atMs,
        endMs: 0,
        text: raw.lines[i].text,
        translation: '',
        words: []
      });
    }
  }

  if (rawLines.length === 0) {
    return createEmptyParsedLyrics();
  }

  rawLines.sort((a: ParsedLyricLine, b: ParsedLyricLine): number => a.atMs - b.atMs);

  // Deduplicate identical (atMs, text) entries while preserving order
  const lines: ParsedLyricLine[] = [];
  for (let i = 0; i < rawLines.length; i++) {
    const cur = rawLines[i];
    let isDup = false;
    for (let j = lines.length - 1; j >= 0 && lines[j].atMs === cur.atMs; j--) {
      if (lines[j].text === cur.text) {
        isDup = true;
        break;
      }
    }
    if (!isDup) {
      lines.push(cur);
    }
  }

  // Precompute next strictly greater timestamp for each line in O(N)
  const nextAtByIdx: number[] = new Array<number>(lines.length);
  let nextDistinctAt = -1;
  for (let i = lines.length - 1; i >= 0; i--) {
    if (i + 1 < lines.length && lines[i + 1].atMs > lines[i].atMs) {
      nextDistinctAt = lines[i + 1].atMs;
    }
    nextAtByIdx[i] = nextDistinctAt;
  }

  // Fill endMs and spread words where missing using O(N + M) endMarker pointer
  let markerIdx = 0;
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    if (line.endMs <= line.atMs) {
      const nextAt = nextAtByIdx[i];
      while (markerIdx < endMarkers.length && endMarkers[markerIdx] <= line.atMs) {
        markerIdx++;
      }
      let markerEnd = 0;
      if (markerIdx < endMarkers.length) {
        const m = endMarkers[markerIdx];
        if (nextAt > line.atMs) {
          markerEnd = m < nextAt ? m : 0;
        } else {
          markerEnd = m;
        }
      }
      if (nextAt > line.atMs) {
        let cap = Math.min(line.atMs + DEFAULT_LINE_SPAN_MS, nextAt);
        if (markerEnd > line.atMs && markerEnd < cap) {
          cap = markerEnd;
        }
        line.endMs = cap > line.atMs ? cap : line.atMs + 1000;
      } else {
        let cap = line.atMs + DEFAULT_LINE_SPAN_MS;
        if (safeDurationMs > line.atMs && safeDurationMs < cap) {
          cap = safeDurationMs;
        }
        if (markerEnd > line.atMs && markerEnd < cap) {
          cap = markerEnd;
        }
        line.endMs = cap > line.atMs ? cap : line.atMs + 1000;
      }
    }
    if (line.words.length === 0) {
      line.words = spreadWords(line.text, line.atMs, line.endMs);
    }
  }

  attachTranslations(lines, data.translation);

  // Detect Japanese language
  let lang = '';
  for (let i = 0; i < lines.length; i++) {
    if (JAPANESE_KANA_RE.test(lines[i].text)) {
      lang = 'ja';
      break;
    }
  }

  const quiets = findQuietSpans(lines, safeDurationMs);
  return {
    lines: lines,
    quiets: quiets,
    lang: lang
  };
}

export function findActiveLineIndex(lines: ParsedLyricLine[], positionMs: number): number {
  const count = lines.length;
  if (count === 0 || !Number.isFinite(positionMs) || positionMs < lines[0].atMs) {
    return -1;
  }
  let lo = 0;
  let hi = count - 1;
  let ans = 0;
  while (lo <= hi) {
    const mid = (lo + hi) >> 1;
    if (lines[mid].atMs <= positionMs) {
      ans = mid;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  return ans;
}

export function isInQuietSpan(quiets: QuietSpan[], positionMs: number): boolean {
  if (!Number.isFinite(positionMs) || positionMs < 0) {
    return false;
  }
  for (let i = 0; i < quiets.length; i++) {
    if (positionMs >= quiets[i].fromMs && positionMs < quiets[i].toMs) {
      return true;
    }
  }
  return false;
}
