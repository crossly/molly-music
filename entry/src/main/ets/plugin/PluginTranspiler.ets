/**
 * Lightweight static ESM export extractor, TypeScript type stripper, and async IIFE module wrapper
 * for single-file MyGo Music plugins running inside HarmonyOS JSVM (V8).
 * Strict ArkTS compliant.
 */

interface ExportBinding {
  localName: string;
  exportName: string;
}

interface TransformResult {
  code: string;
  bindings: ExportBinding[];
}

function isIdentStart(ch: string): boolean {
  if (ch.length === 0) {
    return false;
  }
  const c = ch.charCodeAt(0);
  return (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c === 95 || c === 36;
}

function isIdentPart(ch: string): boolean {
  if (ch.length === 0) {
    return false;
  }
  const c = ch.charCodeAt(0);
  return (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c === 95 || c === 36;
}

function isWhitespace(ch: string): boolean {
  return ch === ' ' || ch === '\t' || ch === '\r' || ch === '\n';
}

function skipString(src: string, start: number): number {
  const quote = src.charAt(start);
  let i = start + 1;
  const len = src.length;
  while (i < len) {
    const ch = src.charAt(i);
    if (ch === '\\') {
      i += 2;
      continue;
    }
    if (ch === quote) {
      return i + 1;
    }
    i++;
  }
  return len;
}

const MAX_NESTING_DEPTH = 64;

function skipTemplateLiteral(src: string, start: number, nestDepth: number = 0): number {
  const len = src.length;
  if (nestDepth > MAX_NESTING_DEPTH) {
    return len;
  }
  let i = start + 1;
  while (i < len) {
    const ch = src.charAt(i);
    if (ch === '\\') {
      i += 2;
      continue;
    }
    if (ch === '`') {
      return i + 1;
    }
    if (ch === '$' && i + 1 < len && src.charAt(i + 1) === '{') {
      i = skipBalanced(src, i + 1, '{', '}', nestDepth + 1);
      continue;
    }
    i++;
  }
  return len;
}

function skipLineComment(src: string, start: number): number {
  let i = start + 2;
  const len = src.length;
  while (i < len && src.charAt(i) !== '\n') {
    i++;
  }
  return i;
}

function skipBlockComment(src: string, start: number): number {
  let i = start + 2;
  const len = src.length;
  while (i + 1 < len) {
    if (src.charAt(i) === '*' && src.charAt(i + 1) === '/') {
      return i + 2;
    }
    i++;
  }
  return len;
}

function skipWsAndComments(src: string, pos: number): number {
  let i = pos;
  const len = src.length;
  while (i < len) {
    const ch = src.charAt(i);
    if (isWhitespace(ch)) {
      i++;
    } else if (ch === '/' && i + 1 < len && src.charAt(i + 1) === '/') {
      i = skipLineComment(src, i);
    } else if (ch === '/' && i + 1 < len && src.charAt(i + 1) === '*') {
      i = skipBlockComment(src, i);
    } else {
      break;
    }
  }
  return i;
}

function unicodePropRange(prop: string): string {
  const p = prop.trim();
  if (p === 'L' || p === 'Letter' || p === 'gc=L' || p === 'General_Category=Letter') {
    return 'A-Za-z\\u00C0-\\u024F\\u0370-\\u03FF\\u0400-\\u04FF\\u3040-\\u30FF\\u3400-\\u4DBF\\u4E00-\\u9FFF\\uAC00-\\uD7AF';
  }
  if (p === 'N' || p === 'Number' || p === 'Nd' || p === 'Decimal_Number') {
    return '0-9\\uFF10-\\uFF19';
  }
  if (p === 'P' || p === 'Punctuation') {
    return '!-/:-@\\[-`{-~\\u3000-\\u303F\\uFF01-\\uFF0F\\uFF1A-\\uFF20\\uFF3B-\\uFF40\\uFF5B-\\uFF65';
  }
  if (p === 'Z' || p === 'Separator' || p === 'Zs') {
    return ' \\t\\r\\n\\u00A0\\u3000';
  }
  if (p === 'Han' || p === 'Script=Han' || p === 'sc=Han' || p === 'scx=Han') {
    return '\\u3400-\\u4DBF\\u4E00-\\u9FFF\\uF900-\\uFAFF';
  }
  if (p === 'Hiragana' || p === 'Script=Hiragana' || p === 'sc=Hiragana') {
    return '\\u3040-\\u309F';
  }
  if (p === 'Katakana' || p === 'Script=Katakana' || p === 'sc=Katakana') {
    return '\\u30A0-\\u30FF';
  }
  if (p === 'Hangul' || p === 'Script=Hangul' || p === 'sc=Hangul') {
    return '\\uAC00-\\uD7AF';
  }
  if (p === 'Latin' || p === 'Script=Latin' || p === 'sc=Latin') {
    return 'A-Za-z\\u00C0-\\u024F';
  }
  if (p === 'S' || p === 'Symbol') {
    return '$+<=>^`|~\\u2000-\\u2BFF';
  }
  if (p === 'M' || p === 'Mark') {
    return '\\u0300-\\u036F';
  }
  return 'A-Za-z0-9\\u3040-\\u30FF\\u4E00-\\u9FFF';
}

function rewriteRegexUnicodeProps(regexLiteral: string): string {
  if (regexLiteral.indexOf('\\p{') < 0 && regexLiteral.indexOf('\\P{') < 0) {
    return regexLiteral;
  }
  const lastSlash = regexLiteral.lastIndexOf('/');
  if (lastSlash <= 0) {
    return regexLiteral;
  }
  const body = regexLiteral.substring(1, lastSlash);
  const flags = regexLiteral.substring(lastSlash + 1);
  const out: string[] = [];
  let inClass = false;
  let i = 0;
  const len = body.length;
  while (i < len) {
    const ch = body.charAt(i);
    if (ch === '\\' && i + 2 < len && (body.charAt(i + 1) === 'p' || body.charAt(i + 1) === 'P') && body.charAt(i + 2) === '{') {
      const closeBrace = body.indexOf('}', i + 3);
      if (closeBrace > i + 3) {
        const isNeg = body.charAt(i + 1) === 'P';
        const propName = body.substring(i + 3, closeBrace);
        const range = unicodePropRange(propName);
        if (inClass) {
          out.push(range);
        } else {
          out.push(isNeg ? `[^${range}]` : `[${range}]`);
        }
        i = closeBrace + 1;
        continue;
      }
    }
    if (ch === '\\' && i + 1 < len) {
      out.push(body.substring(i, i + 2));
      i += 2;
      continue;
    }
    if (ch === '[') {
      inClass = true;
    } else if (ch === ']') {
      inClass = false;
    }
    out.push(ch);
    i++;
  }
  return `/${out.join('')}/${flags}`;
}

function skipRegexLiteral(src: string, start: number): number {
  let i = start + 1;
  const len = src.length;
  let inClass = false;
  while (i < len) {
    const ch = src.charAt(i);
    if (ch === '\\') {
      i += 2;
      continue;
    }
    if (ch === '\n' || ch === '\r') {
      // Unterminated regex literal; bail out as division
      return start + 1;
    }
    if (ch === '[') {
      inClass = true;
    } else if (ch === ']') {
      inClass = false;
    } else if (ch === '/' && !inClass) {
      i++;
      while (i < len && isIdentPart(src.charAt(i))) {
        i++;
      }
      return i;
    }
    i++;
  }
  return start + 1;
}

function canStartRegex(src: string, slashPos: number): boolean {
  let j = slashPos - 1;
  while (j >= 0 && isWhitespace(src.charAt(j))) {
    j--;
  }
  if (j < 0) {
    return true;
  }
  const prev = src.charAt(j);
  if (prev === '+' || prev === '-') {
    if (j > 0 && src.charAt(j - 1) === prev) {
      return false;
    }
    return true;
  }
  // After punctuation/operators (and block-ending `}`), `/` begins a regex literal (not division)
  if (
    prev === '(' || prev === '[' || prev === '{' || prev === '}' || prev === ',' || prev === ';' ||
    prev === ':' || prev === '=' || prev === '?' || prev === '!' || prev === '&' ||
    prev === '|' || prev === '^' || prev === '~' ||
    prev === '*' || prev === '%' || prev === '<' || prev === '>'
  ) {
    return true;
  }
  // After keywords like `return`, `case`, `throw`, `in`, `of`, `typeof`, `void`, `delete`, `await`, `yield`, `new`
  if (isIdentPart(prev)) {
    let k = j;
    while (k >= 0 && isIdentPart(src.charAt(k))) {
      k--;
    }
    const kw = src.substring(k + 1, j + 1);
    return (
      kw === 'return' || kw === 'case' || kw === 'throw' || kw === 'in' || kw === 'of' ||
      kw === 'typeof' || kw === 'void' || kw === 'delete' || kw === 'await' ||
      kw === 'yield' || kw === 'new' || kw === 'else' || kw === 'do'
    );
  }
  return false;
}

function skipBalanced(
  src: string,
  start: number,
  openCh: string,
  closeCh: string,
  nestDepth: number = 0,
  cache?: Map<number, number>
): number {
  const len = src.length;
  if (nestDepth > MAX_NESTING_DEPTH) {
    return len;
  }
  if (cache !== undefined && src.charAt(start) === openCh) {
    const cached = cache.get(start);
    if (cached !== undefined) {
      return cached;
    }
  }
  let i = start;
  let depth = 0;
  const openStack: number[] | null = cache !== undefined ? [] : null;
  while (i < len) {
    const ch = src.charAt(i);
    if (ch === '\'' || ch === '"') {
      i = skipString(src, i);
      continue;
    }
    if (ch === '`') {
      i = skipTemplateLiteral(src, i, nestDepth + 1);
      continue;
    }
    if (ch === '/' && i + 1 < len && src.charAt(i + 1) === '/') {
      i = skipLineComment(src, i);
      continue;
    }
    if (ch === '/' && i + 1 < len && src.charAt(i + 1) === '*') {
      i = skipBlockComment(src, i);
      continue;
    }
    if (ch === '/' && canStartRegex(src, i)) {
      const reEnd = skipRegexLiteral(src, i);
      if (reEnd > i + 1) {
        i = reEnd;
        continue;
      }
    }
    if (ch === openCh) {
      depth++;
      if (openStack !== null) {
        openStack.push(i);
      }
    } else if (ch === closeCh) {
      depth--;
      if (openStack !== null && openStack.length > 0 && cache !== undefined) {
        const matchedOpen = openStack.pop() as number;
        cache.set(matchedOpen, i + 1);
      }
      if (depth <= 0) {
        return i + 1;
      }
    }
    i++;
  }
  if (openStack !== null && cache !== undefined) {
    for (let s = 0; s < openStack.length; s++) {
      cache.set(openStack[s], len);
    }
  }
  return len;
}

function readIdent(src: string, start: number): string {
  let i = start;
  const len = src.length;
  if (i >= len || !isIdentStart(src.charAt(i))) {
    return '';
  }
  i++;
  while (i < len && isIdentPart(src.charAt(i))) {
    i++;
  }
  return src.substring(start, i);
}

function skipTypeExpr(src: string, start: number, stopChars: string): number {
  let i = skipWsAndComments(src, start);
  const len = src.length;
  let angleDepth = 0;
  let parenDepth = 0;
  let braceDepth = 0;
  let bracketDepth = 0;

  while (i < len) {
    const ch = src.charAt(i);
    if (ch === '\'' || ch === '"') {
      i = skipString(src, i);
      continue;
    }
    if (ch === '`') {
      i = skipTemplateLiteral(src, i);
      continue;
    }
    if (ch === '/' && i + 1 < len && src.charAt(i + 1) === '/') {
      i = skipLineComment(src, i);
      continue;
    }
    if (ch === '/' && i + 1 < len && src.charAt(i + 1) === '*') {
      i = skipBlockComment(src, i);
      continue;
    }

    if (angleDepth === 0 && parenDepth === 0 && braceDepth === 0 && bracketDepth === 0) {
      // Stop on logical/comparison operators (`&&`, `||`, `??`, `==`/`===`, `!=`/`!==`, `<=`, `>=`)
      // while allowing single `|` (union) and `&` (intersection) inside type expressions.
      if (i + 1 < len) {
        const nextCh = src.charAt(i + 1);
        if (
          (ch === '&' && nextCh === '&') ||
          (ch === '|' && nextCh === '|') ||
          (ch === '?' && nextCh === '?') ||
          (ch === '=' && nextCh === '=') ||
          (ch === '!' && nextCh === '=') ||
          (ch === '<' && nextCh === '=') ||
          (ch === '>' && nextCh === '=')
        ) {
          break;
        }
      }
      // Stop on arrow `=>` (when not inside function type parens — note simple return type stops on `{` or `=>`)
      if (ch === '=' && i + 1 < len && src.charAt(i + 1) === '>') {
        if (stopChars.indexOf('>') >= 0 || stopChars.indexOf('=') >= 0) {
          break;
        }
      }
      if (stopChars.indexOf(ch) >= 0) {
        // Don't stop on `=` if it's `=>` inside a function type unless stopChars wants it
        if (ch === '=' && i + 1 < len && src.charAt(i + 1) === '>') {
          // Arrow inside type e.g. `(x: number) => void`
          i += 2;
          continue;
        }
        break;
      }
      if (ch === '\n' && stopChars.indexOf('\n') >= 0) {
        break;
      }
    }

    if (ch === '<') {
      angleDepth++;
    } else if (ch === '>') {
      if (angleDepth > 0) {
        angleDepth--;
      } else if (stopChars.indexOf('>') >= 0) {
        break;
      }
    } else if (ch === '(') {
      parenDepth++;
    } else if (ch === ')') {
      if (parenDepth > 0) {
        parenDepth--;
      } else {
        break;
      }
    } else if (ch === '{') {
      if (angleDepth === 0 && parenDepth === 0 && braceDepth === 0 && bracketDepth === 0 && stopChars.indexOf('{') >= 0) {
        break;
      }
      braceDepth++;
    } else if (ch === '}') {
      if (braceDepth > 0) {
        braceDepth--;
      } else {
        break;
      }
    } else if (ch === '[') {
      bracketDepth++;
    } else if (ch === ']') {
      if (bracketDepth > 0) {
        bracketDepth--;
      } else {
        break;
      }
    }
    i++;
  }
  return i;
}

function skipStatementToSemicolonOrNewline(src: string, start: number): number {
  let i = start;
  const len = src.length;
  let braceDepth = 0;
  let parenDepth = 0;
  let bracketDepth = 0;
  let angleDepth = 0;
  while (i < len) {
    const ch = src.charAt(i);
    if (ch === '\'' || ch === '"') {
      i = skipString(src, i);
      continue;
    }
    if (ch === '`') {
      i = skipTemplateLiteral(src, i);
      continue;
    }
    if (ch === '/' && i + 1 < len && src.charAt(i + 1) === '/') {
      i = skipLineComment(src, i);
      continue;
    }
    if (ch === '/' && i + 1 < len && src.charAt(i + 1) === '*') {
      i = skipBlockComment(src, i);
      continue;
    }
    if (ch === '{') {
      braceDepth++;
    } else if (ch === '}') {
      if (braceDepth > 0) {
        braceDepth--;
        if (braceDepth === 0 && parenDepth === 0 && bracketDepth === 0 && angleDepth === 0) {
          const after = skipWsAndComments(src, i + 1);
          if (after < len && src.charAt(after) === ';') {
            return after + 1;
          }
          if (after < len && (src.charAt(after) === '|' || src.charAt(after) === '&')) {
            i = after + 1;
            continue;
          }
          if (readIdent(src, after) === 'from') {
            i = after + 4;
            continue;
          }
          return i + 1;
        }
      }
    } else if (ch === '(') {
      parenDepth++;
    } else if (ch === ')') {
      if (parenDepth > 0) {
        parenDepth--;
      }
    } else if (ch === '[') {
      bracketDepth++;
    } else if (ch === ']') {
      if (bracketDepth > 0) {
        bracketDepth--;
      }
    } else if (ch === '<') {
      angleDepth++;
    } else if (ch === '>') {
      if (angleDepth > 0) {
        angleDepth--;
      }
    } else if (ch === ';' && braceDepth === 0 && parenDepth === 0 && bracketDepth === 0 && angleDepth === 0) {
      return i + 1;
    } else if (ch === '\n' && braceDepth === 0 && parenDepth === 0 && bracketDepth === 0 && angleDepth === 0) {
      const next = skipWsAndComments(src, i + 1);
      if (next < len && (src.charAt(next) === '|' || src.charAt(next) === '&')) {
        i = next + 1;
        continue;
      }
      return i + 1;
    }
    i++;
  }
  return len;
}

function stripParamList(paramsSrc: string): string {
  // Input is the content inside `(...)` excluding outer parens
  const out: string[] = [];
  let i = 0;
  const len = paramsSrc.length;
  let depth = 0;

  while (i < len) {
    const ch = paramsSrc.charAt(i);
    if (ch === '\'' || ch === '"') {
      const end = skipString(paramsSrc, i);
      out.push(paramsSrc.substring(i, end));
      i = end;
      continue;
    }
    if (ch === '`') {
      const end = skipTemplateLiteral(paramsSrc, i);
      out.push(paramsSrc.substring(i, end));
      i = end;
      continue;
    }
    if (ch === '/' && i + 1 < len && paramsSrc.charAt(i + 1) === '/') {
      const end = skipLineComment(paramsSrc, i);
      out.push(paramsSrc.substring(i, end));
      i = end;
      continue;
    }
    if (ch === '/' && i + 1 < len && paramsSrc.charAt(i + 1) === '*') {
      const end = skipBlockComment(paramsSrc, i);
      out.push(paramsSrc.substring(i, end));
      i = end;
      continue;
    }

    if (ch === '{' || ch === '[' || ch === '(') {
      depth++;
      out.push(ch);
      i++;
      continue;
    }
    if (ch === '}' || ch === ']' || ch === ')') {
      if (depth > 0) {
        depth--;
      }
      out.push(ch);
      i++;
      continue;
    }

    // At parameter top level (depth === 0):
    // Handle `param?: Type` or `param: Type` or `{ a, b }: Type`
    if (depth === 0 && ch === '?') {
      const next = skipWsAndComments(paramsSrc, i + 1);
      if (next < len && (paramsSrc.charAt(next) === ':' || paramsSrc.charAt(next) === ',' || paramsSrc.charAt(next) === '=')) {
        i++;
        continue;
      }
    }
    if (depth === 0 && ch === ':') {
      // Skip the type annotation until `,` or `=` at depth 0
      const end = skipTypeExpr(paramsSrc, i + 1, ',=');
      i = end;
      continue;
    }

    // If we hit `=` at depth 0, copy default value expression until top-level `,`
    if (depth === 0 && ch === '=') {
      out.push('=');
      i++;
      let exprDepth = 0;
      while (i < len) {
        const ec = paramsSrc.charAt(i);
        if (ec === '\'' || ec === '"') {
          const end = skipString(paramsSrc, i);
          out.push(paramsSrc.substring(i, end));
          i = end;
          continue;
        }
        if (ec === '`') {
          const end = skipTemplateLiteral(paramsSrc, i);
          out.push(paramsSrc.substring(i, end));
          i = end;
          continue;
        }
        if (ec === '{' || ec === '[' || ec === '(') {
          exprDepth++;
        } else if (ec === '}' || ec === ']' || ec === ')') {
          if (exprDepth > 0) {
            exprDepth--;
          }
        } else if (ec === ',' && exprDepth === 0) {
          break;
        }
        out.push(ec);
        i++;
      }
      continue;
    }

    out.push(ch);
    i++;
  }
  return out.join('');
}

function isKeywordBefore(src: string, pos: number): boolean {
  if (pos <= 0) {
    return false;
  }
  return isIdentPart(src.charAt(pos - 1)) || src.charAt(pos - 1) === '.';
}

function stripAsAssertions(src: string): string {
  const out: string[] = [];
  let i = 0;
  const len = src.length;
  let inExportOrImportBraces = false;
  let braceStartDepth = 0;
  let braceDepth = 0;

  while (i < len) {
    const ch = src.charAt(i);
    if (ch === '\'' || ch === '"') {
      const end = skipString(src, i);
      out.push(src.substring(i, end));
      i = end;
      continue;
    }
    if (ch === '`') {
      const end = skipTemplateLiteral(src, i);
      out.push(src.substring(i, end));
      i = end;
      continue;
    }
    if (ch === '/' && i + 1 < len && src.charAt(i + 1) === '/') {
      const end = skipLineComment(src, i);
      out.push(src.substring(i, end));
      i = end;
      continue;
    }
    if (ch === '/' && i + 1 < len && src.charAt(i + 1) === '*') {
      const end = skipBlockComment(src, i);
      out.push(src.substring(i, end));
      i = end;
      continue;
    }
    if (ch === '/' && canStartRegex(src, i)) {
      const end = skipRegexLiteral(src, i);
      if (end > i + 1) {
        out.push(src.substring(i, end));
        i = end;
        continue;
      }
    }

    if (ch === '{') {
      braceDepth++;
      out.push(ch);
      i++;
      continue;
    }
    if (ch === '}') {
      braceDepth--;
      if (inExportOrImportBraces && braceDepth < braceStartDepth) {
        inExportOrImportBraces = false;
      }
      out.push(ch);
      i++;
      continue;
    }

    if (isIdentStart(ch) && !isKeywordBefore(src, i)) {
      const word = readIdent(src, i);
      const wordEnd = i + word.length;
      if ((word === 'export' || word === 'import') && braceDepth === 0) {
        const after = skipWsAndComments(src, wordEnd);
        if (after < len && src.charAt(after) === '{') {
          inExportOrImportBraces = true;
          braceStartDepth = braceDepth + 1;
        }
      }
      if (word === 'as' && !inExportOrImportBraces) {
        // Check if followed by whitespace and a type token
        if (wordEnd < len && isWhitespace(src.charAt(wordEnd))) {
          const typeStart = skipWsAndComments(src, wordEnd);
          if (typeStart < len) {
            const tc = src.charAt(typeStart);
            if (isIdentStart(tc) || tc === '{' || tc === '(' || tc === '[') {
              const typeEnd = skipTypeExpr(src, typeStart, ',;)]}?:\n');
              out.push(' ');
              i = typeEnd;
              continue;
            }
          }
        }
      }
      out.push(word);
      i = wordEnd;
      continue;
    }

    out.push(ch);
    i++;
  }
  return out.join('');
}

/**
 * Lightweight single-file TypeScript stripper for MyGo plugins.
 * Preserves strings, template literals, and comments.
 */
export function stripTypeScript(source: string): string {
  const out: string[] = [];
  let i = 0;
  const len = source.length;
  let braceDepth = 0;
  const parenCache: Map<number, number> = new Map<number, number>();

  while (i < len) {
    const ch = source.charAt(i);
    if (ch === '\'' || ch === '"') {
      const end = skipString(source, i);
      out.push(source.substring(i, end));
      i = end;
      continue;
    }
    if (ch === '`') {
      const end = skipTemplateLiteral(source, i);
      out.push(source.substring(i, end));
      i = end;
      continue;
    }
    if (ch === '/' && i + 1 < len && source.charAt(i + 1) === '/') {
      const end = skipLineComment(source, i);
      out.push(source.substring(i, end));
      i = end;
      continue;
    }
    if (ch === '/' && i + 1 < len && source.charAt(i + 1) === '*') {
      const end = skipBlockComment(source, i);
      out.push(source.substring(i, end));
      i = end;
      continue;
    }
    if (ch === '/' && canStartRegex(source, i)) {
      const end = skipRegexLiteral(source, i);
      if (end > i + 1) {
        out.push(rewriteRegexUnicodeProps(source.substring(i, end)));
        i = end;
        continue;
      }
    }

    if (ch === '{') {
      braceDepth++;
      out.push(ch);
      i++;
      continue;
    }
    if (ch === '}') {
      if (braceDepth > 0) {
        braceDepth--;
      }
      out.push(ch);
      i++;
      continue;
    }

    if (isIdentStart(ch) && !isKeywordBefore(source, i)) {
      const word = readIdent(source, i);
      const wordEnd = i + word.length;

      // `import type ...`
      if (word === 'import' && braceDepth === 0) {
        const nextPos = skipWsAndComments(source, wordEnd);
        const nextWord = readIdent(source, nextPos);
        if (nextWord === 'type') {
          i = skipStatementToSemicolonOrNewline(source, nextPos + nextWord.length);
          continue;
        }
      }

      // `export type ...` or `export interface ...`
      if (word === 'export' && braceDepth === 0) {
        const nextPos = skipWsAndComments(source, wordEnd);
        const nextWord = readIdent(source, nextPos);
        if (nextWord === 'type') {
          i = skipStatementToSemicolonOrNewline(source, nextPos + nextWord.length);
          continue;
        }
        if (nextWord === 'interface') {
          const braceIdx = source.indexOf('{', nextPos + nextWord.length);
          if (braceIdx >= 0) {
            i = skipBalanced(source, braceIdx, '{', '}');
            continue;
          }
        }
      }

      // `interface Foo ... { ... }`
      if (word === 'interface' && braceDepth === 0) {
        const nextPos = skipWsAndComments(source, wordEnd);
        const name = readIdent(source, nextPos);
        if (name.length > 0) {
          const braceIdx = source.indexOf('{', nextPos + name.length);
          if (braceIdx >= 0) {
            i = skipBalanced(source, braceIdx, '{', '}');
            continue;
          }
        }
      }

      // `type Foo = ...;`
      if (word === 'type' && braceDepth === 0) {
        const nextPos = skipWsAndComments(source, wordEnd);
        const name = readIdent(source, nextPos);
        if (name.length > 0) {
          let afterName = skipWsAndComments(source, nextPos + name.length);
          if (afterName < len && source.charAt(afterName) === '<') {
            afterName = skipBalanced(source, afterName, '<', '>');
            afterName = skipWsAndComments(source, afterName);
          }
          if (afterName < len && source.charAt(afterName) === '=') {
            i = skipStatementToSemicolonOrNewline(source, afterName + 1);
            continue;
          }
        }
      }

      // `function name<T>(params): ReturnType {`
      if (word === 'function') {
        out.push('function');
        let cur = wordEnd;
        const afterFn = skipWsAndComments(source, cur);
        if (afterFn < len && source.charAt(afterFn) === '*') {
          out.push(source.substring(cur, afterFn + 1));
          cur = afterFn + 1;
        }
        const nameStart = skipWsAndComments(source, cur);
        const fnName = readIdent(source, nameStart);
        if (fnName.length > 0) {
          out.push(source.substring(cur, nameStart + fnName.length));
          cur = nameStart + fnName.length;
        }
        const genStart = skipWsAndComments(source, cur);
        if (genStart < len && source.charAt(genStart) === '<') {
          cur = skipBalanced(source, genStart, '<', '>');
        }
        const parenStart = skipWsAndComments(source, cur);
        if (parenStart < len && source.charAt(parenStart) === '(') {
          const parenEnd = skipBalanced(source, parenStart, '(', ')');
          const inner = source.substring(parenStart + 1, parenEnd - 1);
          out.push('(');
          out.push(stripParamList(inner));
          out.push(')');
          cur = parenEnd;

          // Optional return type `: ReturnType` before `{`
          const retStart = skipWsAndComments(source, cur);
          if (retStart < len && source.charAt(retStart) === ':') {
            const retEnd = skipTypeExpr(source, retStart + 1, '{;');
            out.push(' ');
            cur = retEnd;
          }
        }
        i = cur;
        continue;
      }

      // `const/let/var name: Type = ...`
      if (word === 'const' || word === 'let' || word === 'var') {
        out.push(word);
        let cur = wordEnd;
        const declStart = skipWsAndComments(source, cur);
        if (declStart < len) {
          const dc = source.charAt(declStart);
          if (isIdentStart(dc)) {
            const varName = readIdent(source, declStart);
            out.push(source.substring(cur, declStart + varName.length));
            cur = declStart + varName.length;
          } else if (dc === '{' || dc === '[') {
            const closeCh = dc === '{' ? '}' : ']';
            const patEnd = skipBalanced(source, declStart, dc, closeCh);
            out.push(source.substring(cur, patEnd));
            cur = patEnd;
          }
          const colonPos = skipWsAndComments(source, cur);
          if (colonPos < len && source.charAt(colonPos) === ':') {
            const typeEnd = skipTypeExpr(source, colonPos + 1, '=;,\n');
            out.push(' ');
            cur = typeEnd;
          }
        }
        i = cur;
        continue;
      }

      out.push(word);
      i = wordEnd;
      continue;
    }

    // Arrow functions with typed params: `(a: string, b: number): void =>`
    if (ch === '(') {
      const parenEnd = skipBalanced(source, i, '(', ')', 0, parenCache);
      const afterParen = skipWsAndComments(source, parenEnd);
      let isArrow = false;
      let arrowStart = afterParen;
      if (afterParen + 1 < len && source.charAt(afterParen) === '=' && source.charAt(afterParen + 1) === '>') {
        isArrow = true;
      } else if (afterParen < len && source.charAt(afterParen) === ':') {
        const retEnd = skipTypeExpr(source, afterParen + 1, '=>;,\n');
        const checkArrow = skipWsAndComments(source, retEnd);
        if (checkArrow + 1 < len && source.charAt(checkArrow) === '=' && source.charAt(checkArrow + 1) === '>') {
          isArrow = true;
          arrowStart = checkArrow;
        }
      }
      if (isArrow) {
        const inner = source.substring(i + 1, parenEnd - 1);
        out.push('(');
        out.push(stripParamList(inner));
        out.push(') ');
        i = arrowStart;
        continue;
      }
    }

    out.push(ch);
    i++;
  }

  return stripAsAssertions(out.join(''));
}

function parseExportList(listBody: string): ExportBinding[] {
  const bindings: ExportBinding[] = [];
  const items = listBody.split(',');
  for (let i = 0; i < items.length; i++) {
    const raw = items[i].trim();
    if (raw.length === 0) {
      continue;
    }
    // Strip inline comments inside export list if any
    const cleaned = raw.replace(/\/\*[\s\S]*?\*\//g, '').replace(/\/\/.*$/gm, '').trim();
    if (cleaned.length === 0) {
      continue;
    }
    // Handle `type Foo` inside `export { type Foo, bar }`
    if (cleaned.startsWith('type ') || cleaned.startsWith('type\t')) {
      continue;
    }
    const parts = cleaned.split(/\s+as\s+/);
    if (parts.length === 2) {
      const localName = parts[0].trim();
      const exportName = parts[1].trim();
      if (localName.length > 0 && exportName.length > 0) {
        bindings.push({ localName, exportName });
      }
    } else if (parts.length === 1) {
      const name = parts[0].trim();
      if (name.length > 0) {
        bindings.push({ localName: name, exportName: name });
      }
    }
  }
  return bindings;
}

function scanAndTransformExports(source: string): TransformResult {
  const out: string[] = [];
  const bindings: ExportBinding[] = [];
  let i = 0;
  const len = source.length;
  let braceDepth = 0;

  while (i < len) {
    const ch = source.charAt(i);
    if (ch === '\'' || ch === '"') {
      const end = skipString(source, i);
      out.push(source.substring(i, end));
      i = end;
      continue;
    }
    if (ch === '`') {
      const end = skipTemplateLiteral(source, i);
      out.push(source.substring(i, end));
      i = end;
      continue;
    }
    if (ch === '/' && i + 1 < len && source.charAt(i + 1) === '/') {
      const end = skipLineComment(source, i);
      out.push(source.substring(i, end));
      i = end;
      continue;
    }
    if (ch === '/' && i + 1 < len && source.charAt(i + 1) === '*') {
      const end = skipBlockComment(source, i);
      out.push(source.substring(i, end));
      i = end;
      continue;
    }
    if (ch === '/' && canStartRegex(source, i)) {
      const end = skipRegexLiteral(source, i);
      if (end > i + 1) {
        out.push(rewriteRegexUnicodeProps(source.substring(i, end)));
        i = end;
        continue;
      }
    }

    if (ch === '{') {
      braceDepth++;
      out.push(ch);
      i++;
      continue;
    }
    if (ch === '}') {
      if (braceDepth > 0) {
        braceDepth--;
      }
      out.push(ch);
      i++;
      continue;
    }

    if (braceDepth === 0 && isIdentStart(ch) && !isKeywordBefore(source, i)) {
      const word = readIdent(source, i);
      const wordEnd = i + word.length;
      if (word === 'export') {
        const nextPos = skipWsAndComments(source, wordEnd);
        if (nextPos < len) {
          const nextCh = source.charAt(nextPos);
          // `export { a, b as c };`
          if (nextCh === '{') {
            const closeEnd = skipBalanced(source, nextPos, '{', '}');
            const body = source.substring(nextPos + 1, closeEnd - 1);
            const parsed = parseExportList(body);
            for (let k = 0; k < parsed.length; k++) {
              bindings.push(parsed[k]);
            }
            let after = skipWsAndComments(source, closeEnd);
            if (after < len && source.charAt(after) === ';') {
              after++;
            }
            i = after;
            continue;
          }

          const nextWord = readIdent(source, nextPos);
          const afterNext = nextPos + nextWord.length;

          // `export async function foo`
          if (nextWord === 'async') {
            const fnPos = skipWsAndComments(source, afterNext);
            const fnWord = readIdent(source, fnPos);
            if (fnWord === 'function') {
              const namePos = skipWsAndComments(source, fnPos + fnWord.length);
              const fnName = readIdent(source, namePos);
              if (fnName.length > 0) {
                bindings.push({ localName: fnName, exportName: fnName });
              }
              // Emit without `export `
              i = nextPos;
              continue;
            }
          }

          // `export function foo`
          if (nextWord === 'function') {
            let namePos = skipWsAndComments(source, afterNext);
            if (namePos < len && source.charAt(namePos) === '*') {
              namePos = skipWsAndComments(source, namePos + 1);
            }
            const fnName = readIdent(source, namePos);
            if (fnName.length > 0) {
              bindings.push({ localName: fnName, exportName: fnName });
            }
            i = nextPos;
            continue;
          }

          // `export const/let/var foo`
          if (nextWord === 'const' || nextWord === 'let' || nextWord === 'var') {
            const namePos = skipWsAndComments(source, afterNext);
            const varName = readIdent(source, namePos);
            if (varName.length > 0) {
              bindings.push({ localName: varName, exportName: varName });
            }
            i = nextPos;
            continue;
          }

          // `export class Foo`
          if (nextWord === 'class') {
            const namePos = skipWsAndComments(source, afterNext);
            const clsName = readIdent(source, namePos);
            if (clsName.length > 0) {
              bindings.push({ localName: clsName, exportName: clsName });
            }
            i = nextPos;
            continue;
          }

          // `export default ...`
          if (nextWord === 'default') {
            bindings.push({ localName: '__molly_default__', exportName: 'default' });
            out.push('const __molly_default__ = ');
            i = afterNext;
            continue;
          }
        }
      }
      out.push(word);
      i = wordEnd;
      continue;
    }

    out.push(ch);
    i++;
  }

  return {
    code: out.join(''),
    bindings
  };
}

/**
 * Statically extracts all ES module export names from a JS or TS plugin source file.
 */
export function extractExportNames(source: string, isTypeScript: boolean = false): string[] {
  const jsSource = isTypeScript ? stripTypeScript(source) : source;
  const result = scanAndTransformExports(jsSource);
  const seen = new Set<string>();
  const names: string[] = [];
  for (let i = 0; i < result.bindings.length; i++) {
    const name = result.bindings[i].exportName;
    if (!seen.has(name)) {
      seen.add(name);
      names.push(name);
    }
  }
  return names;
}

/**
 * Transforms a single-file ESM plugin (JS or TS) into an async IIFE registering
 * exports on `globalThis.__molly_exports__` and storing the top-level Promise on
 * `globalThis.__molly_ready__`.
 */
export function wrapPluginModule(source: string, isTypeScript: boolean): string {
  const jsSource = isTypeScript ? stripTypeScript(source) : source;
  const transformed = scanAndTransformExports(jsSource);

  const registerLines: string[] = [];
  for (let i = 0; i < transformed.bindings.length; i++) {
    const b = transformed.bindings[i];
    const exportKey = JSON.stringify(b.exportName);
    registerLines.push(
      `  if (typeof ${b.localName} !== "undefined") { globalThis.__molly_exports__[${exportKey}] = ${b.localName}; }`
    );
  }

  return [
    'globalThis.__molly_exports__ = Object.create(null);',
    'globalThis.__molly_ready__ = (async function __molly_plugin_entry__() {',
    transformed.code,
    registerLines.join('\n'),
    '})();'
  ].join('\n');
}
