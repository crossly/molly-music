/**
 * Pure ArkTS cryptographic and encoding utilities for the MyGo plugin runtime.
 * Implements UTF-8, Base64, RFC 1321 MD5, FIPS 197 AES-ECB (PKCS#7), and FIPS 180-4 SHA-256.
 * Strict ArkTS compliant (no any/unknown, explicit types).
 */

const HEX_DIGITS = '0123456789abcdef';
const BASE64_CHARS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
const BASE64_DECODE_TABLE: Int16Array = buildBase64DecodeTable();

function buildBase64DecodeTable(): Int16Array {
  const table = new Int16Array(128);
  table.fill(-1);
  for (let i = 0; i < BASE64_CHARS.length; i++) {
    table[BASE64_CHARS.charCodeAt(i)] = i;
  }
  return table;
}

function decodeBase64Code(code: number): number {
  return code < 128 ? BASE64_DECODE_TABLE[code] : -1;
}

export function stringToUtf8Bytes(text: string): Uint8Array {
  const out: number[] = [];
  for (let i = 0; i < text.length; i++) {
    let cp = text.charCodeAt(i);
    if (cp >= 0xd800 && cp <= 0xdbff && i + 1 < text.length) {
      const next = text.charCodeAt(i + 1);
      if (next >= 0xdc00 && next <= 0xdfff) {
        cp = 0x10000 + ((cp - 0xd800) << 10) + (next - 0xdc00);
        i++;
      }
    }
    if (cp < 0x80) {
      out.push(cp);
    } else if (cp < 0x800) {
      out.push(0xc0 | (cp >> 6));
      out.push(0x80 | (cp & 0x3f));
    } else if (cp < 0x10000) {
      out.push(0xe0 | (cp >> 12));
      out.push(0x80 | ((cp >> 6) & 0x3f));
      out.push(0x80 | (cp & 0x3f));
    } else {
      out.push(0xf0 | (cp >> 18));
      out.push(0x80 | ((cp >> 12) & 0x3f));
      out.push(0x80 | ((cp >> 6) & 0x3f));
      out.push(0x80 | (cp & 0x3f));
    }
  }
  const bytes = new Uint8Array(out.length);
  for (let i = 0; i < out.length; i++) {
    bytes[i] = out[i];
  }
  return bytes;
}

export function utf8BytesToString(bytes: Uint8Array): string {
  const parts: string[] = [];
  let i = 0;
  const len = bytes.length;
  while (i < len) {
    const b0 = bytes[i++];
    if (b0 < 0x80) {
      parts.push(String.fromCharCode(b0));
    } else if ((b0 & 0xe0) === 0xc0 && i < len) {
      const b1 = bytes[i++] & 0x3f;
      parts.push(String.fromCharCode(((b0 & 0x1f) << 6) | b1));
    } else if ((b0 & 0xf0) === 0xe0 && i + 1 < len) {
      const b1 = bytes[i++] & 0x3f;
      const b2 = bytes[i++] & 0x3f;
      parts.push(String.fromCharCode(((b0 & 0x0f) << 12) | (b1 << 6) | b2));
    } else if ((b0 & 0xf8) === 0xf0 && i + 2 < len) {
      const b1 = bytes[i++] & 0x3f;
      const b2 = bytes[i++] & 0x3f;
      const b3 = bytes[i++] & 0x3f;
      const cp = (((b0 & 0x07) << 18) | (b1 << 12) | (b2 << 6) | b3) - 0x10000;
      parts.push(String.fromCharCode(0xd800 | (cp >> 10), 0xdc00 | (cp & 0x3ff)));
    } else {
      parts.push('\ufffd');
    }
  }
  return parts.join('');
}

export function bytesToHex(bytes: Uint8Array): string {
  const chars: string[] = [];
  for (let i = 0; i < bytes.length; i++) {
    const b = bytes[i] & 0xff;
    chars.push(HEX_DIGITS.charAt((b >> 4) & 0x0f));
    chars.push(HEX_DIGITS.charAt(b & 0x0f));
  }
  return chars.join('');
}

export function bytesToBase64(bytes: Uint8Array): string {
  const out: string[] = [];
  let i = 0;
  const len = bytes.length;
  while (i < len) {
    const b0 = bytes[i++];
    const has1 = i < len;
    const b1 = has1 ? bytes[i++] : 0;
    const has2 = i < len;
    const b2 = has2 ? bytes[i++] : 0;
    const triple = (b0 << 16) | (b1 << 8) | b2;
    out.push(BASE64_CHARS.charAt((triple >> 18) & 0x3f));
    out.push(BASE64_CHARS.charAt((triple >> 12) & 0x3f));
    out.push(has1 ? BASE64_CHARS.charAt((triple >> 6) & 0x3f) : '=');
    out.push(has2 ? BASE64_CHARS.charAt(triple & 0x3f) : '=');
  }
  return out.join('');
}

export function base64ToBytes(b64: string): Uint8Array {
  const clean = b64.replace(/[\r\n\t ]+/g, '');
  const len = clean.length;
  if (len === 0) {
    return new Uint8Array(0);
  }
  let pad = 0;
  if (clean.charCodeAt(len - 1) === 61) {
    pad++;
    if (len > 1 && clean.charCodeAt(len - 2) === 61) {
      pad++;
    }
  }
  const outLen = Math.max(0, Math.floor((len * 3) / 4) - pad);
  const res = new Uint8Array(outLen);
  let i = 0;
  let o = 0;
  while (i < len) {
    const c0 = decodeBase64Code(clean.charCodeAt(i++));
    const c1 = i < len ? decodeBase64Code(clean.charCodeAt(i++)) : 0;
    const ch2 = i < len ? clean.charCodeAt(i++) : 61;
    const ch3 = i < len ? clean.charCodeAt(i++) : 61;
    const c2 = ch2 === 61 ? 0 : decodeBase64Code(ch2);
    const c3 = ch3 === 61 ? 0 : decodeBase64Code(ch3);
    const triple = ((c0 & 0x3f) << 18) | ((c1 & 0x3f) << 12) | ((c2 & 0x3f) << 6) | (c3 & 0x3f);
    if (o < outLen) {
      res[o++] = (triple >> 16) & 0xff;
    }
    if (ch2 !== 61 && o < outLen) {
      res[o++] = (triple >> 8) & 0xff;
    }
    if (ch3 !== 61 && o < outLen) {
      res[o++] = triple & 0xff;
    }
  }
  return o === outLen ? res : res.slice(0, o);
}

// ---------- RFC 1321 MD5 ----------

const MD5_SHIFTS: number[] = [
  7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
  5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
  4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
  6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21
];

let md5KCache: Uint32Array | null = null;

function getMd5K(): Uint32Array {
  if (md5KCache !== null) {
    return md5KCache;
  }
  const table = new Uint32Array(64);
  for (let i = 0; i < 64; i++) {
    table[i] = Math.floor(Math.abs(Math.sin(i + 1)) * 4294967296) >>> 0;
  }
  md5KCache = table;
  return table;
}

function rotl32(val: number, shift: number): number {
  return ((val << shift) | (val >>> (32 - shift))) >>> 0;
}

function rotr32(val: number, shift: number): number {
  return ((val >>> shift) | (val << (32 - shift))) >>> 0;
}

function wordToLeHex(word: number): string {
  const bytes = new Uint8Array(4);
  bytes[0] = word & 0xff;
  bytes[1] = (word >>> 8) & 0xff;
  bytes[2] = (word >>> 16) & 0xff;
  bytes[3] = (word >>> 24) & 0xff;
  return bytesToHex(bytes);
}

function wordToBeHex(word: number): string {
  const bytes = new Uint8Array(4);
  bytes[0] = (word >>> 24) & 0xff;
  bytes[1] = (word >>> 16) & 0xff;
  bytes[2] = (word >>> 8) & 0xff;
  bytes[3] = word & 0xff;
  return bytesToHex(bytes);
}

export function md5Hex(text: string): string {
  const src = stringToUtf8Bytes(text);
  const srcLen = src.length;
  const paddedLen = (((srcLen + 8) >> 6) + 1) << 6;
  const buf = new Uint8Array(paddedLen);
  for (let i = 0; i < srcLen; i++) {
    buf[i] = src[i];
  }
  buf[srcLen] = 0x80;

  const bitLenLo = (srcLen << 3) >>> 0;
  const bitLenHi = Math.floor(srcLen / 0x20000000) >>> 0;
  const lenOffset = paddedLen - 8;
  buf[lenOffset] = bitLenLo & 0xff;
  buf[lenOffset + 1] = (bitLenLo >>> 8) & 0xff;
  buf[lenOffset + 2] = (bitLenLo >>> 16) & 0xff;
  buf[lenOffset + 3] = (bitLenLo >>> 24) & 0xff;
  buf[lenOffset + 4] = bitLenHi & 0xff;
  buf[lenOffset + 5] = (bitLenHi >>> 8) & 0xff;
  buf[lenOffset + 6] = (bitLenHi >>> 16) & 0xff;
  buf[lenOffset + 7] = (bitLenHi >>> 24) & 0xff;

  const K = getMd5K();
  const M = new Uint32Array(16);

  let a0 = 0x67452301;
  let b0 = 0xefcdab89;
  let c0 = 0x98badcfe;
  let d0 = 0x10325476;

  for (let offset = 0; offset < paddedLen; offset += 64) {
    for (let j = 0; j < 16; j++) {
      const idx = offset + (j << 2);
      M[j] = (buf[idx] | (buf[idx + 1] << 8) | (buf[idx + 2] << 16) | (buf[idx + 3] << 24)) >>> 0;
    }

    let A = a0;
    let B = b0;
    let C = c0;
    let D = d0;

    for (let i = 0; i < 64; i++) {
      let F = 0;
      let g = 0;
      if (i < 16) {
        F = ((B & C) | ((~B) & D)) >>> 0;
        g = i;
      } else if (i < 32) {
        F = ((D & B) | ((~D) & C)) >>> 0;
        g = (5 * i + 1) & 15;
      } else if (i < 48) {
        F = (B ^ C ^ D) >>> 0;
        g = (3 * i + 5) & 15;
      } else {
        F = (C ^ (B | (~D))) >>> 0;
        g = (7 * i) & 15;
      }

      const sum = (A + F + K[i] + M[g]) >>> 0;
      A = D;
      D = C;
      C = B;
      B = (B + rotl32(sum, MD5_SHIFTS[i])) >>> 0;
    }

    a0 = (a0 + A) >>> 0;
    b0 = (b0 + B) >>> 0;
    c0 = (c0 + C) >>> 0;
    d0 = (d0 + D) >>> 0;
  }

  return wordToLeHex(a0) + wordToLeHex(b0) + wordToLeHex(c0) + wordToLeHex(d0);
}

// ---------- FIPS 180-4 SHA-256 ----------

let sha256KCache: Uint32Array | null = null;
let sha256H0Cache: Uint32Array | null = null;

function firstNPrimes(count: number): number[] {
  const primes: number[] = [];
  let candidate = 2;
  while (primes.length < count) {
    let isPrime = true;
    for (let i = 0; i < primes.length; i++) {
      const p = primes[i];
      if (p * p > candidate) {
        break;
      }
      if (candidate % p === 0) {
        isPrime = false;
        break;
      }
    }
    if (isPrime) {
      primes.push(candidate);
    }
    candidate++;
  }
  return primes;
}

function getSha256Constants(): Uint32Array {
  if (sha256KCache !== null) {
    return sha256KCache;
  }
  const primes = firstNPrimes(64);
  const k = new Uint32Array(64);
  const h0 = new Uint32Array(8);
  for (let i = 0; i < 64; i++) {
    const cbrtFrac = Math.pow(primes[i], 1 / 3) % 1;
    k[i] = Math.floor(cbrtFrac * 4294967296) >>> 0;
  }
  for (let i = 0; i < 8; i++) {
    const sqrtFrac = Math.sqrt(primes[i]) % 1;
    h0[i] = Math.floor(sqrtFrac * 4294967296) >>> 0;
  }
  sha256KCache = k;
  sha256H0Cache = h0;
  return k;
}

export function sha256Hex(text: string): string {
  const K = getSha256Constants();
  const H0 = sha256H0Cache as Uint32Array;
  const src = stringToUtf8Bytes(text);
  const srcLen = src.length;
  const paddedLen = (((srcLen + 8) >> 6) + 1) << 6;
  const buf = new Uint8Array(paddedLen);
  for (let i = 0; i < srcLen; i++) {
    buf[i] = src[i];
  }
  buf[srcLen] = 0x80;

  const bitLenHi = Math.floor(srcLen / 0x20000000) >>> 0;
  const bitLenLo = (srcLen << 3) >>> 0;
  const lenOffset = paddedLen - 8;
  buf[lenOffset] = (bitLenHi >>> 24) & 0xff;
  buf[lenOffset + 1] = (bitLenHi >>> 16) & 0xff;
  buf[lenOffset + 2] = (bitLenHi >>> 8) & 0xff;
  buf[lenOffset + 3] = bitLenHi & 0xff;
  buf[lenOffset + 4] = (bitLenLo >>> 24) & 0xff;
  buf[lenOffset + 5] = (bitLenLo >>> 16) & 0xff;
  buf[lenOffset + 6] = (bitLenLo >>> 8) & 0xff;
  buf[lenOffset + 7] = bitLenLo & 0xff;

  let h0 = H0[0];
  let h1 = H0[1];
  let h2 = H0[2];
  let h3 = H0[3];
  let h4 = H0[4];
  let h5 = H0[5];
  let h6 = H0[6];
  let h7 = H0[7];

  const W = new Uint32Array(64);

  for (let offset = 0; offset < paddedLen; offset += 64) {
    for (let i = 0; i < 16; i++) {
      const idx = offset + (i << 2);
      W[i] = ((buf[idx] << 24) | (buf[idx + 1] << 16) | (buf[idx + 2] << 8) | buf[idx + 3]) >>> 0;
    }
    for (let i = 16; i < 64; i++) {
      const s0 = (rotr32(W[i - 15], 7) ^ rotr32(W[i - 15], 18) ^ (W[i - 15] >>> 3)) >>> 0;
      const s1 = (rotr32(W[i - 2], 17) ^ rotr32(W[i - 2], 19) ^ (W[i - 2] >>> 10)) >>> 0;
      W[i] = (W[i - 16] + s0 + W[i - 7] + s1) >>> 0;
    }

    let a = h0;
    let b = h1;
    let c = h2;
    let d = h3;
    let e = h4;
    let f = h5;
    let g = h6;
    let h = h7;

    for (let i = 0; i < 64; i++) {
      const S1 = (rotr32(e, 6) ^ rotr32(e, 11) ^ rotr32(e, 25)) >>> 0;
      const ch = ((e & f) ^ ((~e) & g)) >>> 0;
      const temp1 = (h + S1 + ch + K[i] + W[i]) >>> 0;
      const S0 = (rotr32(a, 2) ^ rotr32(a, 13) ^ rotr32(a, 22)) >>> 0;
      const maj = ((a & b) ^ (a & c) ^ (b & c)) >>> 0;
      const temp2 = (S0 + maj) >>> 0;

      h = g;
      g = f;
      f = e;
      e = (d + temp1) >>> 0;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) >>> 0;
    }

    h0 = (h0 + a) >>> 0;
    h1 = (h1 + b) >>> 0;
    h2 = (h2 + c) >>> 0;
    h3 = (h3 + d) >>> 0;
    h4 = (h4 + e) >>> 0;
    h5 = (h5 + f) >>> 0;
    h6 = (h6 + g) >>> 0;
    h7 = (h7 + h) >>> 0;
  }

  return wordToBeHex(h0) + wordToBeHex(h1) + wordToBeHex(h2) + wordToBeHex(h3) +
    wordToBeHex(h4) + wordToBeHex(h5) + wordToBeHex(h6) + wordToBeHex(h7);
}

// ---------- FIPS 197 AES-128/192/256 ECB with PKCS#7 ----------

let aesSboxCache: Uint8Array | null = null;

function gfMul(a: number, b: number): number {
  let res = 0;
  let x = a & 0xff;
  let y = b & 0xff;
  for (let i = 0; i < 8; i++) {
    if ((y & 1) !== 0) {
      res ^= x;
    }
    const hiBit = (x & 0x80) !== 0;
    x = (x << 1) & 0xff;
    if (hiBit) {
      x ^= 0x1b;
    }
    y >>= 1;
  }
  return res;
}

function gfInv(a: number): number {
  if (a === 0) {
    return 0;
  }
  // a^254 in GF(2^8)
  let result = 1;
  let base = a & 0xff;
  let exp = 254;
  while (exp > 0) {
    if ((exp & 1) !== 0) {
      result = gfMul(result, base);
    }
    base = gfMul(base, base);
    exp >>= 1;
  }
  return result;
}

function rotl8(val: number, shift: number): number {
  return (((val << shift) | (val >>> (8 - shift))) & 0xff);
}

function getAesSbox(): Uint8Array {
  if (aesSboxCache !== null) {
    return aesSboxCache;
  }
  const sbox = new Uint8Array(256);
  for (let i = 0; i < 256; i++) {
    const inv = gfInv(i);
    sbox[i] = (inv ^ rotl8(inv, 1) ^ rotl8(inv, 2) ^ rotl8(inv, 3) ^ rotl8(inv, 4) ^ 0x63) & 0xff;
  }
  aesSboxCache = sbox;
  return sbox;
}

function expandAesKey(keyBytes: Uint8Array, sbox: Uint8Array): Uint8Array {
  const nk = keyBytes.length >> 2; // 4, 6, or 8
  const nr = nk + 6;               // 10, 12, or 14
  const totalBytes = 16 * (nr + 1);
  const w = new Uint8Array(totalBytes);
  for (let i = 0; i < keyBytes.length; i++) {
    w[i] = keyBytes[i];
  }

  let rcon = 1;
  const totalWords = 4 * (nr + 1);
  for (let i = nk; i < totalWords; i++) {
    const prev = (i - 1) << 2;
    let t0 = w[prev];
    let t1 = w[prev + 1];
    let t2 = w[prev + 2];
    let t3 = w[prev + 3];

    if (i % nk === 0) {
      const tmp = t0;
      t0 = sbox[t1] ^ rcon;
      t1 = sbox[t2];
      t2 = sbox[t3];
      t3 = sbox[tmp];
      rcon = gfMul(rcon, 2);
    } else if (nk > 6 && i % nk === 4) {
      t0 = sbox[t0];
      t1 = sbox[t1];
      t2 = sbox[t2];
      t3 = sbox[t3];
    }

    const base = (i - nk) << 2;
    const dst = i << 2;
    w[dst] = w[base] ^ t0;
    w[dst + 1] = w[base + 1] ^ t1;
    w[dst + 2] = w[base + 2] ^ t2;
    w[dst + 3] = w[base + 3] ^ t3;
  }
  return w;
}

function encryptAesBlock(
  input: Uint8Array,
  inOffset: number,
  output: Uint8Array,
  outOffset: number,
  roundKeys: Uint8Array,
  nr: number,
  sbox: Uint8Array
): void {
  const s = new Uint8Array(16);
  for (let i = 0; i < 16; i++) {
    s[i] = input[inOffset + i] ^ roundKeys[i];
  }

  for (let round = 1; round <= nr; round++) {
    // SubBytes
    for (let i = 0; i < 16; i++) {
      s[i] = sbox[s[i]];
    }

    // ShiftRows (column-major state)
    const r1 = s[1];
    s[1] = s[5];
    s[5] = s[9];
    s[9] = s[13];
    s[13] = r1;

    const r2a = s[2];
    const r2b = s[6];
    s[2] = s[10];
    s[6] = s[14];
    s[10] = r2a;
    s[14] = r2b;

    const r3 = s[15];
    s[15] = s[11];
    s[11] = s[7];
    s[7] = s[3];
    s[3] = r3;

    // MixColumns (all rounds except final)
    if (round < nr) {
      for (let col = 0; col < 4; col++) {
        const idx = col << 2;
        const a0 = s[idx];
        const a1 = s[idx + 1];
        const a2 = s[idx + 2];
        const a3 = s[idx + 3];
        s[idx] = gfMul(a0, 2) ^ gfMul(a1, 3) ^ a2 ^ a3;
        s[idx + 1] = a0 ^ gfMul(a1, 2) ^ gfMul(a2, 3) ^ a3;
        s[idx + 2] = a0 ^ a1 ^ gfMul(a2, 2) ^ gfMul(a3, 3);
        s[idx + 3] = gfMul(a0, 3) ^ a1 ^ a2 ^ gfMul(a3, 2);
      }
    }

    // AddRoundKey
    const rkOffset = round << 4;
    for (let i = 0; i < 16; i++) {
      s[i] ^= roundKeys[rkOffset + i];
    }
  }

  for (let i = 0; i < 16; i++) {
    output[outOffset + i] = s[i];
  }
}

export function aesEcbEncryptHex(key: string, text: string): string {
  const keyBytes = stringToUtf8Bytes(key);
  if (keyBytes.length !== 16 && keyBytes.length !== 24 && keyBytes.length !== 32) {
    throw new Error(`AES key must be 16, 24, or 32 bytes (got ${keyBytes.length})`);
  }
  const plain = stringToUtf8Bytes(text);
  const padLen = 16 - (plain.length % 16);
  const padded = new Uint8Array(plain.length + padLen);
  for (let i = 0; i < plain.length; i++) {
    padded[i] = plain[i];
  }
  for (let i = plain.length; i < padded.length; i++) {
    padded[i] = padLen;
  }

  const sbox = getAesSbox();
  const roundKeys = expandAesKey(keyBytes, sbox);
  const nr = (keyBytes.length >> 2) + 6;
  const cipher = new Uint8Array(padded.length);

  for (let offset = 0; offset < padded.length; offset += 16) {
    encryptAesBlock(padded, offset, cipher, offset, roundKeys, nr, sbox);
  }
  return bytesToHex(cipher);
}
