export interface WorkspaceDiffLine {
  kind: 'context' | 'del' | 'add';
  text: string;
}

export function isSafeSandboxId(rawId: string): boolean {
  if (!rawId || rawId.length === 0 || rawId.length > 96) {
    return false;
  }
  if (rawId !== rawId.trim() || rawId.indexOf('\0') >= 0 || rawId.indexOf('..') >= 0) {
    return false;
  }
  if (rawId.endsWith('.')) {
    return false;
  }
  return /^[A-Za-z0-9][A-Za-z0-9._-]{0,95}$/.test(rawId);
}

export function sanitizeSandboxWorkspaceId(rawId: string, makeFreshId: () => string): string {
  const clean = (rawId || '').trim();
  if (isSafeSandboxId(clean)) {
    return clean;
  }
  const fresh = (makeFreshId() || '').replace(/[^A-Za-z0-9_-]/g, '');
  return 'ws-' + (fresh.length > 0 ? fresh : String(Date.now()));
}

export function hasTraversalPathSegment(rawPath: string): boolean {
  const normalized = (rawPath || '').replace(/\\/g, '/');
  if (normalized.indexOf('\0') >= 0) {
    return true;
  }
  const segs = normalized.split('/');
  for (let i = 0; i < segs.length; i++) {
    if (segs[i] === '.' || segs[i] === '..') {
      return true;
    }
  }
  return false;
}

export function resolveRestoredWorkspaceRootPath(
  filesDir: string,
  rawRootPath: string,
  workspaceId: string,
  makeFreshId: () => string
): string {
  const baseDir = (filesDir || '').replace(/\\/g, '/').replace(/\/+$/, '');
  const wsBase = baseDir + '/workspaces/';
  const cleanRoot = (rawRootPath || '').replace(/\\/g, '/').replace(/\/+$/, '');
  if (cleanRoot.startsWith(wsBase) && !hasTraversalPathSegment(cleanRoot)) {
    const child = cleanRoot.slice(wsBase.length);
    if (child.indexOf('/') < 0 && isSafeSandboxId(child)) {
      return wsBase + child;
    }
  }
  const safeId = sanitizeSandboxWorkspaceId(workspaceId, makeFreshId);
  return wsBase + safeId;
}

export function sanitizeAttachmentId(rawId: string, makeFreshId: () => string): string {
  const clean = (rawId || '').trim();
  if (clean.length > 0 && clean.length <= 96 && /^[A-Za-z0-9][A-Za-z0-9_-]{0,95}$/.test(clean)) {
    return clean;
  }
  const fresh = (makeFreshId() || '').replace(/[^A-Za-z0-9_-]/g, '');
  return 'att_' + (fresh.length > 0 ? fresh : String(Date.now()));
}

export function buildSafeAttachmentTargetPath(
  filesDir: string,
  name: string,
  makeFreshId: () => string
): string {
  const baseDir = (filesDir || '').replace(/\\/g, '/').replace(/\/+$/, '');
  const rawParts = (name || '').split('.');
  const rawExt = rawParts.length > 1 ? (rawParts[rawParts.length - 1] || '') : '';
  const ext = rawExt.replace(/[^a-zA-Z0-9]/g, '').toLowerCase().slice(0, 12) || 'bin';
  const fresh = (makeFreshId() || '').replace(/[^A-Za-z0-9_-]/g, '');
  const stem = 'att_' + (fresh.length > 0 ? fresh : String(Date.now()));
  return baseDir + '/attachments/' + stem + '.' + ext;
}

/**
 * Resolves a relative path safely inside workspaceRoot and throws if it escapes the sandbox.
 */
export function resolveSafeWorkspacePath(workspaceRoot: string, relativePath: string): string {
  const cleanRoot = workspaceRoot.replace(/\\/g, '/').replace(/\/+$/, '');
  if (cleanRoot.length === 0) {
    throw new Error('工作区根目录不能为空');
  }
  if (hasTraversalPathSegment(cleanRoot)) {
    throw new Error('工作区根目录路径不安全');
  }
  const rawRel = (relativePath || '.').replace(/\\/g, '/').trim();
  if (rawRel.startsWith('/') || /^[A-Za-z]:/.test(rawRel)) {
    throw new Error('禁止访问绝对路径，请使用工作区相对路径');
  }
  const segments = rawRel.split('/');
  const stack: string[] = [];
  for (let i = 0; i < segments.length; i++) {
    const seg = segments[i].trim();
    if (seg.length === 0 || seg === '.') {
      continue;
    }
    if (seg === '..') {
      if (stack.length === 0) {
        throw new Error(`路径越界拒绝访问: ${relativePath}`);
      }
      stack.pop();
    } else {
      stack.push(seg);
    }
  }
  if (stack.length === 0) {
    return cleanRoot;
  }
  return `${cleanRoot}/${stack.join('/')}`;
}

export const MAX_GLOB_PATTERN_LENGTH = 256;
export const MAX_GLOB_WORK_BUDGET = 250000;

export function matchSimpleGlob(relPath: string, pattern: string, workBudgetRef?: number[]): boolean {
  const cleanPattern = pattern.trim().replace(/\\/g, '/').toLowerCase();
  if (cleanPattern.length > MAX_GLOB_PATTERN_LENGTH) {
    throw new Error(`Glob 模式长度超过上限 (${MAX_GLOB_PATTERN_LENGTH} 字符)`);
  }
  if (cleanPattern.length === 0 || cleanPattern === '*' || cleanPattern === '**' || cleanPattern === '**/*') {
    return true;
  }
  const text = relPath.replace(/\\/g, '/').toLowerCase();
  // Tokenize glob into linear-time DP ops: 'any_dir' (** /), 'any_all' (**), 'any_seg' (*), 'one_seg' (?), or literal char
  // Collapse consecutive redundant '*'/'**'/'**/' tokens so degenerate patterns cannot inflate DP rows.
  const tokenKind: number[] = []; // 0=lit, 1=one_seg(?), 2=any_seg(*), 3=any_all(**), 4=any_dir(**/)
  const tokenChar: number[] = [];
  let pi = 0;
  while (pi < cleanPattern.length) {
    const ch = cleanPattern.charAt(pi);
    if (ch === '*') {
      let starEnd = pi + 1;
      while (starEnd < cleanPattern.length && cleanPattern.charAt(starEnd) === '*') {
        starEnd += 1;
      }
      const isDouble = (starEnd - pi) >= 2;
      if (isDouble) {
        if (starEnd < cleanPattern.length && cleanPattern.charAt(starEnd) === '/') {
          const prevKind = tokenKind.length > 0 ? tokenKind[tokenKind.length - 1] : -1;
          if (prevKind !== 4 && prevKind !== 3) {
            tokenKind.push(4);
            tokenChar.push(0);
          }
          pi = starEnd + 1;
        } else {
          const prevKind = tokenKind.length > 0 ? tokenKind[tokenKind.length - 1] : -1;
          if (prevKind !== 3) {
            tokenKind.push(3);
            tokenChar.push(0);
          }
          pi = starEnd;
        }
      } else {
        const prevKind = tokenKind.length > 0 ? tokenKind[tokenKind.length - 1] : -1;
        if (prevKind !== 2 && prevKind !== 3) {
          tokenKind.push(2);
          tokenChar.push(0);
        }
        pi = starEnd;
      }
    } else if (ch === '?') {
      tokenKind.push(1);
      tokenChar.push(0);
      pi += 1;
    } else {
      tokenKind.push(0);
      tokenChar.push(cleanPattern.charCodeAt(pi));
      pi += 1;
    }
  }

  const m = tokenKind.length;
  const n = text.length;
  const cellCost = m * (n + 1);
  if (workBudgetRef) {
    workBudgetRef[0] -= cellCost;
    if (workBudgetRef[0] < 0) {
      throw new Error('glob 匹配超出计算预算，请简化匹配模式或缩小搜索目录');
    }
  } else if (cellCost > MAX_GLOB_WORK_BUDGET) {
    throw new Error('glob 匹配超出计算预算，请简化匹配模式');
  }

  let prev = new Uint8Array(n + 1);
  let curr = new Uint8Array(n + 1);
  prev[0] = 1;
  for (let ti = 0; ti < m; ti++) {
    curr.fill(0);
    const kind = tokenKind[ti];
    const lit = tokenChar[ti];
    if (kind === 3) {
      // ** matches 0 or more of any character
      let seen = 0;
      for (let j = 0; j <= n; j++) {
        if (prev[j] === 1) seen = 1;
        curr[j] = seen;
      }
    } else if (kind === 4) {
      // **/ matches empty OR any prefix ending with '/'
      let seen = 0;
      for (let j = 0; j <= n; j++) {
        if (prev[j] === 1) {
          curr[j] = 1;
          seen = 1;
        }
        if (seen === 1 && j > 0 && text.charCodeAt(j - 1) === 47) {
          curr[j] = 1;
        }
      }
    } else if (kind === 2) {
      // * matches 0 or more non-'/' characters
      let active = 0;
      for (let j = 0; j <= n; j++) {
        if (j > 0 && text.charCodeAt(j - 1) === 47) {
          active = 0;
        }
        if (prev[j] === 1) {
          active = 1;
        }
        curr[j] = active;
      }
    } else if (kind === 1) {
      // ? matches 1 non-'/' character
      for (let j = 1; j <= n; j++) {
        if (prev[j - 1] === 1 && text.charCodeAt(j - 1) !== 47) {
          curr[j] = 1;
        }
      }
    } else {
      for (let j = 1; j <= n; j++) {
        if (prev[j - 1] === 1 && text.charCodeAt(j - 1) === lit) {
          curr[j] = 1;
        }
      }
    }
    const tmp = prev;
    prev = curr;
    curr = tmp;
  }
  return prev[n] === 1;
}

export function redactEnvSecrets(text: string, secretValues: string[]): string {
  let out = text;
  for (let i = 0; i < secretValues.length; i++) {
    const val = secretValues[i];
    if (val && val.length >= 4) {
      out = out.split(val).join('***');
    }
  }
  return out;
}

/**
 * Generates a standard unified diff string between oldText and newText.
 */
export function buildUnifiedDiff(relPath: string, oldText: string, newText: string): string {
  if (oldText === newText) {
    return '';
  }
  const oldLines = oldText.length === 0 ? [] : oldText.split('\n');
  const newLines = newText.length === 0 ? [] : newText.split('\n');

  // Trim common prefix and suffix for compact, fast LCS on bounded files.
  let prefix = 0;
  while (prefix < oldLines.length && prefix < newLines.length && oldLines[prefix] === newLines[prefix]) {
    prefix += 1;
  }
  let suffix = 0;
  while (
    suffix < oldLines.length - prefix &&
    suffix < newLines.length - prefix &&
    oldLines[oldLines.length - 1 - suffix] === newLines[newLines.length - 1 - suffix]
  ) {
    suffix += 1;
  }

  const midOld = oldLines.slice(prefix, oldLines.length - suffix);
  const midNew = newLines.slice(prefix, newLines.length - suffix);
  const ops: WorkspaceDiffLine[] = [];

  const ctxStart = Math.max(0, prefix - 2);
  for (let i = ctxStart; i < prefix; i++) {
    ops.push({ kind: 'context', text: oldLines[i] });
  }

  if (midOld.length * midNew.length <= 40000) {
    const m = midOld.length;
    const n = midNew.length;
    const dp: number[][] = [];
    for (let i = 0; i <= m; i++) {
      dp.push(new Array<number>(n + 1).fill(0));
    }
    for (let i = m - 1; i >= 0; i--) {
      for (let j = n - 1; j >= 0; j--) {
        if (midOld[i] === midNew[j]) {
          dp[i][j] = dp[i + 1][j + 1] + 1;
        } else {
          dp[i][j] = dp[i + 1][j] >= dp[i][j + 1] ? dp[i + 1][j] : dp[i][j + 1];
        }
      }
    }
    let i = 0;
    let j = 0;
    while (i < m && j < n) {
      if (midOld[i] === midNew[j]) {
        ops.push({ kind: 'context', text: midOld[i] });
        i += 1;
        j += 1;
      } else if (dp[i + 1][j] >= dp[i][j + 1]) {
        ops.push({ kind: 'del', text: midOld[i] });
        i += 1;
      } else {
        ops.push({ kind: 'add', text: midNew[j] });
        j += 1;
      }
    }
    while (i < m) {
      ops.push({ kind: 'del', text: midOld[i] });
      i += 1;
    }
    while (j < n) {
      ops.push({ kind: 'add', text: midNew[j] });
      j += 1;
    }
  } else {
    for (let i = 0; i < midOld.length; i++) {
      ops.push({ kind: 'del', text: midOld[i] });
    }
    for (let j = 0; j < midNew.length; j++) {
      ops.push({ kind: 'add', text: midNew[j] });
    }
  }

  const tailStart = oldLines.length - suffix;
  const tailEnd = Math.min(oldLines.length, tailStart + 2);
  for (let i = tailStart; i < tailEnd; i++) {
    ops.push({ kind: 'context', text: oldLines[i] });
  }

  const hunkOldCount = (prefix - ctxStart) + midOld.length + (tailEnd - tailStart);
  const hunkNewCount = (prefix - ctxStart) + midNew.length + (tailEnd - tailStart);
  const header =
    `--- a/${relPath}\n+++ b/${relPath}\n@@ -${ctxStart + 1},${hunkOldCount} +${ctxStart + 1},${hunkNewCount} @@`;
  const body = ops.map((op: WorkspaceDiffLine): string => {
    const ch = op.kind === 'del' ? '-' : (op.kind === 'add' ? '+' : ' ');
    return `${ch}${op.text}`;
  });
  return `${header}\n${body.join('\n')}`;
}

export const MAX_WORKSPACE_EDIT_BYTES = 128 * 1024;
export const MAX_WORKSPACE_EDIT_LINES = 2000;
export const MAX_WORKSPACE_TEXT_READ_BYTES = 1024 * 1024;
export const MAX_WORKSPACE_READ_SCAN_BYTES = 2 * 1024 * 1024;
export const MAX_WORKSPACE_READ_OUTPUT_CHARS = 24000;
export const MAX_WORKSPACE_WRITE_BYTES = 2 * 1024 * 1024;
export const MAX_WORKSPACE_IMPORT_BYTES = 20 * 1024 * 1024;
export const MAX_WORKSPACE_IMAGE_BYTES = 10 * 1024 * 1024;

export type WorkspacePreviewKind = 'html' | 'markdown' | 'svg' | 'mermaid' | '';

export interface WorkspaceTextSnapshot {
  relPath: string;
  content: string;
  lineEnding: '\n' | '\r\n';
  hasBom: boolean;
  byteSize: number;
  lineCount: number;
}

export interface WorkspaceTextValidation {
  ok: boolean;
  reason?: string;
  text: string;
  lineEnding: '\n' | '\r\n';
  hasBom: boolean;
  lineCount: number;
}

/** Determine whether a workspace file path maps to an editable rich preview format. */
export function previewKindForWorkspacePath(relPath: string): WorkspacePreviewKind {
  const lower = (relPath || '').trim().toLowerCase();
  if (lower.endsWith('.html') || lower.endsWith('.htm')) return 'html';
  if (lower.endsWith('.md') || lower.endsWith('.markdown')) return 'markdown';
  if (lower.endsWith('.svg')) return 'svg';
  if (lower.endsWith('.mmd') || lower.endsWith('.mermaid')) return 'mermaid';
  return '';
}

function decodeUtf8StrictOrLossy(bytes: Uint8Array): string {
  // Decode UTF-8 without depending on Kit-specific TextDecoder so pure unit tests also run cleanly.
  let out = '';
  let i = 0;
  while (i < bytes.length) {
    const b0 = bytes[i];
    if (b0 < 0x80) {
      out += String.fromCharCode(b0);
      i += 1;
    } else if ((b0 & 0xe0) === 0xc0 && i + 1 < bytes.length) {
      const b1 = bytes[i + 1] & 0x3f;
      out += String.fromCharCode(((b0 & 0x1f) << 6) | b1);
      i += 2;
    } else if ((b0 & 0xf0) === 0xe0 && i + 2 < bytes.length) {
      const b1 = bytes[i + 1] & 0x3f;
      const b2 = bytes[i + 2] & 0x3f;
      out += String.fromCharCode(((b0 & 0x0f) << 12) | (b1 << 6) | b2);
      i += 3;
    } else if ((b0 & 0xf8) === 0xf0 && i + 3 < bytes.length) {
      const b1 = bytes[i + 1] & 0x3f;
      const b2 = bytes[i + 2] & 0x3f;
      const b3 = bytes[i + 3] & 0x3f;
      const cp = (((b0 & 0x07) << 18) | (b1 << 12) | (b2 << 6) | b3) - 0x10000;
      out += String.fromCharCode(0xd800 + (cp >> 10), 0xdc00 + (cp & 0x3ff));
      i += 4;
    } else {
      out += '\ufffd';
      i += 1;
    }
  }
  return out;
}

function encodeUtf8Bytes(text: string): Uint8Array {
  const out: number[] = [];
  for (let i = 0; i < text.length; i++) {
    let cp = text.charCodeAt(i);
    if (cp >= 0xd800 && cp <= 0xdbff && i + 1 < text.length) {
      const low = text.charCodeAt(i + 1);
      if (low >= 0xdc00 && low <= 0xdfff) {
        cp = 0x10000 + ((cp - 0xd800) << 10) + (low - 0xdc00);
        i++;
      }
    }
    if (cp < 0x80) {
      out.push(cp);
    } else if (cp < 0x800) {
      out.push(0xc0 | (cp >> 6), 0x80 | (cp & 0x3f));
    } else if (cp < 0x10000) {
      out.push(0xe0 | (cp >> 12), 0x80 | ((cp >> 6) & 0x3f), 0x80 | (cp & 0x3f));
    } else {
      out.push(
        0xf0 | (cp >> 18),
        0x80 | ((cp >> 12) & 0x3f),
        0x80 | ((cp >> 6) & 0x3f),
        0x80 | (cp & 0x3f)
      );
    }
  }
  return new Uint8Array(out);
}

/** Validate text snapshot byte size (<= 128 KiB), absence of NUL bytes, line count (<= 2000), BOM & line endings. */
export function validateEditableTextBytes(bytes: Uint8Array): WorkspaceTextValidation {
  if (bytes.length > MAX_WORKSPACE_EDIT_BYTES) {
    return {
      ok: false,
      reason: `文件超过 ${Math.floor(MAX_WORKSPACE_EDIT_BYTES / 1024)} KiB 编辑上限，请使用外部编辑器`,
      text: '',
      lineEnding: '\n',
      hasBom: false,
      lineCount: 0
    };
  }
  for (let i = 0; i < bytes.length; i++) {
    if (bytes[i] === 0) {
      return {
        ok: false,
        reason: '检测到二进制或 NUL 字节，无法作为纯文本编辑',
        text: '',
        lineEnding: '\n',
        hasBom: false,
        lineCount: 0
      };
    }
  }
  const hasBom = bytes.length >= 3 && bytes[0] === 0xef && bytes[1] === 0xbb && bytes[2] === 0xbf;
  const payload = hasBom ? bytes.subarray(3) : bytes;
  const decoded = decodeUtf8StrictOrLossy(payload);
  const lineEnding: '\n' | '\r\n' = decoded.includes('\r\n') ? '\r\n' : '\n';
  const normalized = decoded.replace(/\r\n/g, '\n');
  const lineCount = normalized.length === 0 ? 1 : normalized.split('\n').length;
  if (lineCount > MAX_WORKSPACE_EDIT_LINES) {
    return {
      ok: false,
      reason: `文件超过 ${MAX_WORKSPACE_EDIT_LINES} 行预览编辑限制`,
      text: '',
      lineEnding,
      hasBom,
      lineCount
    };
  }
  return {
    ok: true,
    text: normalized,
    lineEnding,
    hasBom,
    lineCount
  };
}

/** Re-encode edited text preserving original line endings and UTF-8 BOM. */
export function encodeEditableTextSnapshot(content: string, lineEnding: '\n' | '\r\n', hasBom: boolean): Uint8Array {
  const normalized = (content || '').replace(/\r\n/g, '\n');
  const finalStr = lineEnding === '\r\n' ? normalized.replace(/\n/g, '\r\n') : normalized;
  const body = encodeUtf8Bytes(finalStr);
  if (!hasBom) return body;
  const withBom = new Uint8Array(body.length + 3);
  withBom[0] = 0xef;
  withBom[1] = 0xbb;
  withBom[2] = 0xbf;
  withBom.set(body, 3);
  return withBom;
}

export interface WorkspaceLineRangeResult {
  text: string;
  isBinary: boolean;
  truncatedByOutputCap: boolean;
  truncatedByScanCap: boolean;
  linesCollected: number;
  lastLineSeen: number;
}

/**
 * Streaming line-range collector that enforces binary detection, output character cap,
 * and total scanned byte cap in O(1) memory without ever buffering whole files.
 */
export class WorkspaceLineRangeCollector {
  private readonly startLine: number;
  private readonly endLine: number;
  private readonly maxOutputChars: number;
  private readonly maxScanBytes: number;
  private currentLine: number = 1;
  private pendingLine: string = '';
  private pendingCR: boolean = false;
  private outParts: string[] = [];
  private outChars: number = 0;
  private scannedBytes: number = 0;
  private isBinary: boolean = false;
  private truncatedByOutputCap: boolean = false;
  private truncatedByScanCap: boolean = false;
  private pastEndLine: boolean = false;

  constructor(
    startLine: number = 1,
    endLine: number = Number.MAX_SAFE_INTEGER,
    maxOutputChars: number = MAX_WORKSPACE_READ_OUTPUT_CHARS,
    maxScanBytes: number = MAX_WORKSPACE_READ_SCAN_BYTES
  ) {
    this.startLine = Math.max(1, Math.floor(startLine));
    this.endLine = endLine >= this.startLine ? Math.floor(endLine) : Number.MAX_SAFE_INTEGER;
    this.maxOutputChars = Math.max(64, Math.floor(maxOutputChars));
    this.maxScanBytes = Math.max(64, Math.floor(maxScanBytes));
  }

  isDone(): boolean {
    return this.isBinary || this.pastEndLine || this.truncatedByOutputCap || this.truncatedByScanCap;
  }

  private appendOutputLine(lineNumber: number, content: string): boolean {
    const prefix = this.outParts.length > 0 ? '\n' : '';
    const formatted = `${lineNumber}: ${content}`;
    const remaining = this.maxOutputChars - this.outChars;
    if (remaining <= 0) {
      this.truncatedByOutputCap = true;
      return false;
    }
    if (prefix.length + formatted.length <= remaining) {
      this.outParts.push(formatted);
      this.outChars += prefix.length + formatted.length;
      return true;
    }
    const availForLine = remaining - prefix.length;
    if (availForLine > 0) {
      this.outParts.push(formatted.slice(0, availForLine));
      this.outChars = this.maxOutputChars;
    }
    this.truncatedByOutputCap = true;
    return false;
  }

  private flushLine(): boolean {
    const ln = this.currentLine;
    const text = this.pendingLine;
    this.pendingLine = '';
    this.currentLine += 1;
    if (ln >= this.startLine && ln <= this.endLine) {
      if (!this.appendOutputLine(ln, text)) {
        return false;
      }
    }
    if (this.currentLine > this.endLine) {
      this.pastEndLine = true;
      return false;
    }
    return true;
  }

  pushChunk(textChunk: string, rawByteLength: number, hasNulByte: boolean = false): boolean {
    if (this.isDone()) {
      return false;
    }
    if (hasNulByte || textChunk.indexOf('\0') >= 0) {
      this.isBinary = true;
      this.pendingLine = '';
      return false;
    }
    this.scannedBytes += Math.max(0, rawByteLength);

    const len = textChunk.length;
    for (let i = 0; i < len; i++) {
      const ch = textChunk.charAt(i);
      if (this.pendingCR) {
        this.pendingCR = false;
        if (ch === '\n') {
          if (!this.flushLine()) {
            return false;
          }
          continue;
        }
        if (this.currentLine >= this.startLine && this.currentLine <= this.endLine) {
          this.pendingLine += '\r';
        }
      }
      if (ch === '\r') {
        this.pendingCR = true;
        continue;
      }
      if (ch === '\n') {
        if (!this.flushLine()) {
          return false;
        }
        continue;
      }
      if (this.currentLine >= this.startLine && this.currentLine <= this.endLine) {
        this.pendingLine += ch;
        const capAllowance = this.maxOutputChars - this.outChars;
        if (this.pendingLine.length > capAllowance + 32) {
          this.appendOutputLine(this.currentLine, this.pendingLine);
          this.pendingLine = '';
          this.truncatedByOutputCap = true;
          return false;
        }
      }
    }

    if (!this.isDone() && this.scannedBytes >= this.maxScanBytes) {
      this.truncatedByScanCap = true;
      return false;
    }
    return true;
  }

  finish(): WorkspaceLineRangeResult {
    if (!this.isDone() && this.pendingLine.length > 0 && this.currentLine >= this.startLine && this.currentLine <= this.endLine) {
      this.appendOutputLine(this.currentLine, this.pendingLine);
      this.pendingLine = '';
    }
    const base = this.outParts.join('\n');
    let text = base;
    if (this.truncatedByScanCap) {
      const note = `\n\n[已停止扫描：已达到单次读取扫描上限 ${Math.round(this.maxScanBytes / 1024)} KiB，请缩小行号范围或查看前部内容]`;
      text = base.length > 0 ? base + note : note.trim();
    } else if (this.truncatedByOutputCap) {
      text = base + `\n\n[输出已截断至 ${this.maxOutputChars} 字符，请通过 start_line / end_line 分段读取]`;
    }
    return {
      text,
      isBinary: this.isBinary,
      truncatedByOutputCap: this.truncatedByOutputCap,
      truncatedByScanCap: this.truncatedByScanCap,
      linesCollected: this.outParts.length,
      lastLineSeen: this.currentLine
    };
  }
}

export function sanitizeWorkspaceImportFileName(rawName: string, fallbackIndex: number): string {
  let decoded = rawName || '';
  try {
    decoded = decodeURIComponent(decoded);
  } catch (_) {}
  let cleaned = decoded.replace(/[\\/:*?"<>|\x00-\x1f]/g, '_').trim();
  cleaned = cleaned.replace(/^\.+/, '').replace(/\.+$/, '').trim();
  if (cleaned.length === 0 || cleaned === '.' || cleaned === '..') {
    cleaned = `import_${fallbackIndex + 1}`;
  }
  if (cleaned.length > 180) {
    const dot = cleaned.lastIndexOf('.');
    if (dot > 0 && cleaned.length - dot <= 16) {
      cleaned = cleaned.slice(0, 180 - (cleaned.length - dot)) + cleaned.slice(dot);
    } else {
      cleaned = cleaned.slice(0, 180);
    }
  }
  return cleaned;
}

export function allocateUniqueWorkspaceFileName(
  baseName: string,
  existingLowerNames: Set<string>,
  activeReservedKeys?: Set<string>,
  rootKeyPrefix: string = ''
): string {
  const isTaken = (candidate: string): boolean => {
    const lower = candidate.toLowerCase();
    if (existingLowerNames.has(lower)) {
      return true;
    }
    if (activeReservedKeys && activeReservedKeys.has(rootKeyPrefix + lower)) {
      return true;
    }
    return false;
  };
  const reserve = (candidate: string): string => {
    const lower = candidate.toLowerCase();
    existingLowerNames.add(lower);
    if (activeReservedKeys) {
      activeReservedKeys.add(rootKeyPrefix + lower);
    }
    return candidate;
  };

  if (!isTaken(baseName)) {
    return reserve(baseName);
  }
  const dot = baseName.lastIndexOf('.');
  const hasExt = dot > 0 && dot < baseName.length - 1;
  const stem = hasExt ? baseName.slice(0, dot) : baseName;
  const ext = hasExt ? baseName.slice(dot) : '';
  let seq = 2;
  while (seq < 10000) {
    const candidate = `${stem} (${seq})${ext}`;
    if (!isTaken(candidate)) {
      return reserve(candidate);
    }
    seq += 1;
  }
  let suffix = Date.now();
  while (isTaken(`${stem}_${suffix}${ext}`)) {
    suffix += 1;
  }
  return reserve(`${stem}_${suffix}${ext}`);
}

export function isWorkspaceFileExistsError(err: Object | undefined): boolean {
  if (!err || typeof err !== 'object') {
    return false;
  }
  const rec = err as Record<string, Object>;
  const code = Number(rec['code']);
  // HarmonyOS CoreFileKit File exists = 13900015; POSIX EEXIST = 17
  if (code === 13900015 || code === 17) {
    return true;
  }
  const msg = String(rec['message'] || '').toLowerCase();
  return msg.indexOf('file exists') >= 0 || msg.indexOf('eexist') >= 0;
}

// ===== Linear-Time (ReDoS-Free) Thompson NFA Regex Engine for Workspace grep =====

export const MAX_GREP_REGEX_PATTERN_LENGTH = 256;
export const MAX_GREP_NFA_STATES = 512;
export const MAX_GREP_LINE_CHARS = 16384;
export const MAX_GREP_STEP_BUDGET = 2000000;

interface RegexCharRange {
  lo: number;
  hi: number;
}

interface RegexCharClassSpec {
  negated: boolean;
  ranges: RegexCharRange[];
  shorthands: string[];
}

type RegexAstKind = 'empty' | 'literal' | 'any' | 'class' | 'anchor' | 'seq' | 'alt' | 'quant';
type RegexAnchorKind = 'start' | 'end' | 'word_bound' | 'non_word_bound';

interface RegexAstNode {
  kind: RegexAstKind;
  ch?: number;
  cls?: RegexCharClassSpec;
  anchor?: RegexAnchorKind;
  items?: RegexAstNode[];
  child?: RegexAstNode;
  min?: number;
  max?: number; // -1 means unbounded
}

type NfaNodeOp = 'literal' | 'any' | 'class' | 'split' | 'anchor_start' | 'anchor_end' | 'word_bound' | 'non_word_bound' | 'match';

interface NfaNode {
  op: NfaNodeOp;
  ch: number;
  cls?: RegexCharClassSpec;
  out1: number;
  out2: number;
}

interface NfaFragment {
  start: number;
  outs: number[]; // encoded as (nodeIndex * 2 + (isOut2 ? 1 : 0))
}

function isWordCode(code: number): boolean {
  return (code >= 48 && code <= 57) ||
    (code >= 65 && code <= 90) ||
    (code >= 97 && code <= 122) ||
    code === 95;
}

function isSpaceCode(code: number): boolean {
  return code === 32 || code === 9 || code === 10 || code === 13 || code === 12 || code === 11 || code === 0xa0;
}

function toAsciiLowerCode(code: number): number {
  return (code >= 65 && code <= 90) ? code + 32 : code;
}

function matchShorthandCode(sh: string, code: number): boolean {
  if (sh === 'd') return code >= 48 && code <= 57;
  if (sh === 'D') return !(code >= 48 && code <= 57);
  if (sh === 'w') return isWordCode(code);
  if (sh === 'W') return !isWordCode(code);
  if (sh === 's') return isSpaceCode(code);
  if (sh === 'S') return !isSpaceCode(code);
  return false;
}

function matchCharClassCode(cls: RegexCharClassSpec, code: number, ignoreCase: boolean): boolean {
  let hit = false;
  const loCode = ignoreCase ? toAsciiLowerCode(code) : code;
  const hiCode = (ignoreCase && code >= 97 && code <= 122) ? code - 32 : code;
  for (let i = 0; i < cls.ranges.length; i++) {
    const r = cls.ranges[i];
    if ((code >= r.lo && code <= r.hi) || (ignoreCase && ((loCode >= r.lo && loCode <= r.hi) || (hiCode >= r.lo && hiCode <= r.hi)))) {
      hit = true;
      break;
    }
  }
  if (!hit) {
    for (let i = 0; i < cls.shorthands.length; i++) {
      if (matchShorthandCode(cls.shorthands[i], code)) {
        hit = true;
        break;
      }
    }
  }
  return cls.negated ? !hit : hit;
}

class SafeRegexParser {
  private readonly src: string;
  private pos: number = 0;
  private groupDepth: number = 0;

  constructor(src: string) {
    this.src = src;
  }

  parse(): RegexAstNode {
    const node = this.parseAlt();
    if (this.pos < this.src.length) {
      throw new Error('正则表达式包含未匹配的右括号或语法错误');
    }
    return node;
  }

  private parseAlt(): RegexAstNode {
    const branches: RegexAstNode[] = [this.parseSeq()];
    while (this.pos < this.src.length && this.src.charAt(this.pos) === '|') {
      this.pos += 1;
      branches.push(this.parseSeq());
    }
    if (branches.length === 1) {
      return branches[0];
    }
    return { kind: 'alt', items: branches };
  }

  private parseSeq(): RegexAstNode {
    const items: RegexAstNode[] = [];
    while (this.pos < this.src.length) {
      const ch = this.src.charAt(this.pos);
      if (ch === '|' || ch === ')') {
        break;
      }
      items.push(this.parseQuant());
    }
    if (items.length === 0) {
      return { kind: 'empty' };
    }
    if (items.length === 1) {
      return items[0];
    }
    return { kind: 'seq', items };
  }

  private parseQuant(): RegexAstNode {
    const atom = this.parseAtom();
    if (this.pos >= this.src.length) {
      return atom;
    }
    const ch = this.src.charAt(this.pos);
    let min = -1;
    let max = -1;
    if (ch === '*') {
      min = 0;
      max = -1;
      this.pos += 1;
    } else if (ch === '+') {
      min = 1;
      max = -1;
      this.pos += 1;
    } else if (ch === '?') {
      min = 0;
      max = 1;
      this.pos += 1;
    } else if (ch === '{') {
      const saved = this.pos;
      const parsed = this.tryParseBraceQuant();
      if (parsed) {
        min = parsed[0];
        max = parsed[1];
      } else {
        this.pos = saved;
        return atom;
      }
    } else {
      return atom;
    }
    // Accept optional lazy modifier ('*?', '+?', '??', '{m,n}?')
    if (this.pos < this.src.length && this.src.charAt(this.pos) === '?') {
      this.pos += 1;
    }
    if (this.pos < this.src.length) {
      const nextCh = this.src.charAt(this.pos);
      if (nextCh === '*' || nextCh === '+' || nextCh === '?') {
        throw new Error('正则表达式包含无效的连续量词');
      }
    }
    if (atom.kind === 'anchor') {
      throw new Error('正则表达式不支持对锚点应用量词');
    }
    return { kind: 'quant', child: atom, min, max };
  }

  private tryParseBraceQuant(): number[] | undefined {
    this.pos += 1; // skip '{'
    const minStart = this.pos;
    while (this.pos < this.src.length && this.src.charCodeAt(this.pos) >= 48 && this.src.charCodeAt(this.pos) <= 57) {
      this.pos += 1;
    }
    if (this.pos === minStart || this.pos >= this.src.length) {
      return undefined;
    }
    const minVal = parseInt(this.src.slice(minStart, this.pos), 10);
    if (this.src.charAt(this.pos) === '}') {
      this.pos += 1;
      if (minVal > 64) {
        throw new Error('正则表达式重复次数过大（上限 64）');
      }
      return [minVal, minVal];
    }
    if (this.src.charAt(this.pos) !== ',') {
      return undefined;
    }
    this.pos += 1;
    if (this.pos < this.src.length && this.src.charAt(this.pos) === '}') {
      this.pos += 1;
      if (minVal > 64) {
        throw new Error('正则表达式重复次数过大（上限 64）');
      }
      return [minVal, -1];
    }
    const maxStart = this.pos;
    while (this.pos < this.src.length && this.src.charCodeAt(this.pos) >= 48 && this.src.charCodeAt(this.pos) <= 57) {
      this.pos += 1;
    }
    if (this.pos === maxStart || this.pos >= this.src.length || this.src.charAt(this.pos) !== '}') {
      return undefined;
    }
    const maxVal = parseInt(this.src.slice(maxStart, this.pos), 10);
    this.pos += 1;
    if (maxVal < minVal) {
      throw new Error('正则表达式重复范围无效');
    }
    if (maxVal > 64) {
      throw new Error('正则表达式重复次数过大（上限 64）');
    }
    return [minVal, maxVal];
  }

  private parseAtom(): RegexAstNode {
    const ch = this.src.charAt(this.pos);
    if (ch === '(') {
      this.groupDepth += 1;
      if (this.groupDepth > 16) {
        throw new Error('正则表达式分组嵌套层级过深');
      }
      this.pos += 1;
      if (this.pos < this.src.length && this.src.charAt(this.pos) === '?') {
        if (this.pos + 1 < this.src.length && this.src.charAt(this.pos + 1) === ':') {
          this.pos += 2;
        } else {
          throw new Error('安全 grep 正则不支持前后瞻或扩展分组语法，请使用标准正则');
        }
      }
      const inner = this.parseAlt();
      if (this.pos >= this.src.length || this.src.charAt(this.pos) !== ')') {
        throw new Error('正则表达式缺少右括号');
      }
      this.pos += 1;
      this.groupDepth -= 1;
      return inner;
    }
    if (ch === '[') {
      return this.parseClass();
    }
    if (ch === '^') {
      this.pos += 1;
      return { kind: 'anchor', anchor: 'start' };
    }
    if (ch === '$') {
      this.pos += 1;
      return { kind: 'anchor', anchor: 'end' };
    }
    if (ch === '.') {
      this.pos += 1;
      return { kind: 'any' };
    }
    if (ch === '*' || ch === '+' || ch === '?') {
      throw new Error('正则表达式量词缺少目标元素');
    }
    if (ch === '\\') {
      return this.parseEscapeAtom();
    }
    this.pos += 1;
    return { kind: 'literal', ch: ch.charCodeAt(0) };
  }

  private parseHexDigits(count: number): number {
    if (this.pos + count > this.src.length) {
      throw new Error('正则表达式十六进制转义不完整');
    }
    const hex = this.src.slice(this.pos, this.pos + count);
    if (!/^[0-9a-fA-F]+$/.test(hex)) {
      throw new Error('正则表达式十六进制转义无效');
    }
    this.pos += count;
    return parseInt(hex, 16);
  }

  private parseEscapeCode(): number {
    if (this.pos >= this.src.length) {
      throw new Error('正则表达式末尾存在孤立转义符');
    }
    const esc = this.src.charAt(this.pos);
    this.pos += 1;
    if (esc === 'n') return 10;
    if (esc === 'r') return 13;
    if (esc === 't') return 9;
    if (esc === 'f') return 12;
    if (esc === 'v') return 11;
    if (esc === '0') return 0;
    if (esc === 'x') return this.parseHexDigits(2);
    if (esc === 'u') return this.parseHexDigits(4);
    return esc.charCodeAt(0);
  }

  private parseEscapeAtom(): RegexAstNode {
    this.pos += 1; // skip '\'
    if (this.pos >= this.src.length) {
      throw new Error('正则表达式末尾存在孤立转义符');
    }
    const esc = this.src.charAt(this.pos);
    if (esc >= '1' && esc <= '9') {
      throw new Error('安全 grep 正则不支持反向引用 (\\1-\\9)');
    }
    if (esc === 'd' || esc === 'D' || esc === 'w' || esc === 'W' || esc === 's' || esc === 'S') {
      this.pos += 1;
      return { kind: 'class', cls: { negated: false, ranges: [], shorthands: [esc] } };
    }
    if (esc === 'b') {
      this.pos += 1;
      return { kind: 'anchor', anchor: 'word_bound' };
    }
    if (esc === 'B') {
      this.pos += 1;
      return { kind: 'anchor', anchor: 'non_word_bound' };
    }
    return { kind: 'literal', ch: this.parseEscapeCode() };
  }

  private parseClass(): RegexAstNode {
    this.pos += 1; // skip '['
    let negated = false;
    if (this.pos < this.src.length && this.src.charAt(this.pos) === '^') {
      negated = true;
      this.pos += 1;
    }
    const ranges: RegexCharRange[] = [];
    const shorthands: string[] = [];
    let first = true;
    while (this.pos < this.src.length) {
      const ch = this.src.charAt(this.pos);
      if (ch === ']' && !first) {
        this.pos += 1;
        return { kind: 'class', cls: { negated, ranges, shorthands } };
      }
      first = false;
      let startCode = -1;
      let isShort = false;
      if (ch === '\\') {
        this.pos += 1;
        if (this.pos >= this.src.length) {
          throw new Error('字符类转义不完整');
        }
        const esc = this.src.charAt(this.pos);
        if (esc === 'd' || esc === 'D' || esc === 'w' || esc === 'W' || esc === 's' || esc === 'S') {
          this.pos += 1;
          shorthands.push(esc);
          isShort = true;
        } else {
          startCode = this.parseEscapeCode();
        }
      } else {
        startCode = ch.charCodeAt(0);
        this.pos += 1;
      }
      if (!isShort && this.pos + 1 < this.src.length && this.src.charAt(this.pos) === '-' && this.src.charAt(this.pos + 1) !== ']') {
        this.pos += 1; // skip '-'
        let endCode = -1;
        if (this.src.charAt(this.pos) === '\\') {
          this.pos += 1;
          endCode = this.parseEscapeCode();
        } else {
          endCode = this.src.charCodeAt(this.pos);
          this.pos += 1;
        }
        if (endCode < startCode) {
          throw new Error('正则表达式字符类范围无效');
        }
        ranges.push({ lo: startCode, hi: endCode });
      } else if (!isShort) {
        ranges.push({ lo: startCode, hi: startCode });
      }
    }
    throw new Error('正则表达式字符类缺少右括号 ]');
  }
}

export class SafeLinearRegex {
  private readonly nodes: NfaNode[];
  private readonly startState: number;
  private readonly ignoreCase: boolean;

  constructor(nodes: NfaNode[], startState: number, ignoreCase: boolean) {
    this.nodes = nodes;
    this.startState = startState;
    this.ignoreCase = ignoreCase;
  }

  stateCount(): number {
    return this.nodes.length;
  }

  private addState(
    target: number[],
    rootId: number,
    line: string,
    effectiveLen: number,
    pos: number,
    visitedGen: Int32Array,
    gen: number
  ): void {
    const stack: number[] = [rootId];
    while (stack.length > 0) {
      const id = stack.pop()!;
      if (id < 0 || visitedGen[id] === gen) {
        continue;
      }
      visitedGen[id] = gen;
      const node = this.nodes[id];
      if (node.op === 'split') {
        if (node.out2 >= 0) stack.push(node.out2);
        if (node.out1 >= 0) stack.push(node.out1);
      } else if (node.op === 'anchor_start') {
        if (pos === 0 && node.out1 >= 0) stack.push(node.out1);
      } else if (node.op === 'anchor_end') {
        if (pos === effectiveLen && node.out1 >= 0) stack.push(node.out1);
      } else if (node.op === 'word_bound') {
        const leftWord = pos > 0 && isWordCode(line.charCodeAt(pos - 1));
        const rightWord = pos < effectiveLen && isWordCode(line.charCodeAt(pos));
        if (leftWord !== rightWord && node.out1 >= 0) stack.push(node.out1);
      } else if (node.op === 'non_word_bound') {
        const leftWord = pos > 0 && isWordCode(line.charCodeAt(pos - 1));
        const rightWord = pos < effectiveLen && isWordCode(line.charCodeAt(pos));
        if (leftWord === rightWord && node.out1 >= 0) stack.push(node.out1);
      } else {
        target.push(id);
      }
    }
  }

  test(rawLine: string, stepBudgetRef?: number[]): boolean {
    // Normalize CRLF by excluding a trailing '\r' so '$' and '\b' match before CRLF line endings
    // without silently truncating long lines (NFA runs in O(1) memory across the entire line,
    // strictly bounded by stepBudget).
    const len = (rawLine.length > 0 && rawLine.charCodeAt(rawLine.length - 1) === 13)
      ? rawLine.length - 1
      : rawLine.length;
    const budget: number[] = stepBudgetRef ? stepBudgetRef : [MAX_GREP_STEP_BUDGET];
    const startAnchored = this.nodes[this.startState].op === 'anchor_start';
    const visitedGen = new Int32Array(this.nodes.length);
    let gen = 1;
    let curr: number[] = [];
    let next: number[] = [];

    this.addState(curr, this.startState, rawLine, len, 0, visitedGen, gen);
    for (let pos = 0; pos <= len; pos++) {
      for (let i = 0; i < curr.length; i++) {
        if (this.nodes[curr[i]].op === 'match') {
          return true;
        }
      }
      if (pos === len) {
        break;
      }
      if (startAnchored && curr.length === 0) {
        return false;
      }
      budget[0] -= Math.max(1, curr.length);
      if (budget[0] <= 0) {
        throw new Error('grep 正则匹配超出步数预算，扫描未完成，请缩小搜索范围或简化正则');
      }
      const code = rawLine.charCodeAt(pos);
      const cmpCode = this.ignoreCase ? toAsciiLowerCode(code) : code;
      next.length = 0;
      gen += 1;
      for (let i = 0; i < curr.length; i++) {
        const node = this.nodes[curr[i]];
        let matched = false;
        if (node.op === 'literal') {
          matched = cmpCode === node.ch;
        } else if (node.op === 'any') {
          matched = code !== 10 && code !== 13;
        } else if (node.op === 'class' && node.cls) {
          matched = matchCharClassCode(node.cls, code, this.ignoreCase);
        }
        if (matched && node.out1 >= 0) {
          this.addState(next, node.out1, rawLine, len, pos + 1, visitedGen, gen);
        }
      }
      // Seed unanchored start for matches beginning at pos + 1
      if (!startAnchored) {
        this.addState(next, this.startState, rawLine, len, pos + 1, visitedGen, gen);
      }
      const tmp = curr;
      curr = next;
      next = tmp;
    }
    return false;
  }
}

export function compileSafeLinearRegex(pattern: string, ignoreCase: boolean = true): SafeLinearRegex {
  if (!pattern || pattern.length === 0) {
    throw new Error('正则表达式不能为空');
  }
  if (pattern.length > MAX_GREP_REGEX_PATTERN_LENGTH) {
    throw new Error(`正则表达式长度超过上限 (${MAX_GREP_REGEX_PATTERN_LENGTH} 字符)`);
  }
  const ast = new SafeRegexParser(pattern).parse();
  const nodes: NfaNode[] = [];

  const emit = (op: NfaNodeOp, ch: number, cls: RegexCharClassSpec | undefined, out1: number, out2: number): number => {
    if (nodes.length >= MAX_GREP_NFA_STATES) {
      throw new Error('正则表达式编译后状态数超过安全上限，请简化表达式');
    }
    const idx = nodes.length;
    nodes.push({ op, ch, cls, out1, out2 });
    return idx;
  };

  const patch = (outs: number[], target: number): void => {
    for (let i = 0; i < outs.length; i++) {
      const enc = outs[i];
      const idx = Math.floor(enc / 2);
      if ((enc % 2) === 0) {
        nodes[idx].out1 = target;
      } else {
        nodes[idx].out2 = target;
      }
    }
  };

  const compileNode = (node: RegexAstNode): NfaFragment => {
    if (node.kind === 'empty') {
      const s = emit('split', 0, undefined, -1, -1);
      return { start: s, outs: [s * 2] };
    }
    if (node.kind === 'literal') {
      const rawCode = node.ch || 0;
      const code = ignoreCase ? toAsciiLowerCode(rawCode) : rawCode;
      const s = emit('literal', code, undefined, -1, -1);
      return { start: s, outs: [s * 2] };
    }
    if (node.kind === 'any') {
      const s = emit('any', 0, undefined, -1, -1);
      return { start: s, outs: [s * 2] };
    }
    if (node.kind === 'class') {
      const s = emit('class', 0, node.cls, -1, -1);
      return { start: s, outs: [s * 2] };
    }
    if (node.kind === 'anchor') {
      const op: NfaNodeOp = node.anchor === 'start'
        ? 'anchor_start'
        : (node.anchor === 'end'
          ? 'anchor_end'
          : (node.anchor === 'word_bound' ? 'word_bound' : 'non_word_bound'));
      const s = emit(op, 0, undefined, -1, -1);
      return { start: s, outs: [s * 2] };
    }
    if (node.kind === 'seq') {
      const items = node.items || [];
      if (items.length === 0) {
        return compileNode({ kind: 'empty' });
      }
      let cur = compileNode(items[0]);
      for (let i = 1; i < items.length; i++) {
        const nxt = compileNode(items[i]);
        patch(cur.outs, nxt.start);
        cur = { start: cur.start, outs: nxt.outs };
      }
      return cur;
    }
    if (node.kind === 'alt') {
      const items = node.items || [];
      if (items.length === 0) {
        return compileNode({ kind: 'empty' });
      }
      let cur = compileNode(items[0]);
      for (let i = 1; i < items.length; i++) {
        const rhs = compileNode(items[i]);
        const s = emit('split', 0, undefined, cur.start, rhs.start);
        cur = { start: s, outs: cur.outs.concat(rhs.outs) };
      }
      return cur;
    }
    // Quantifier: min..max (-1 unbounded)
    const child = node.child!;
    const min = node.min || 0;
    const max = node.max !== undefined ? node.max : -1;
    const frags: NfaFragment[] = [];
    for (let i = 0; i < min; i++) {
      frags.push(compileNode(child));
    }
    if (max === -1) {
      const body = compileNode(child);
      const s = emit('split', 0, undefined, body.start, -1);
      patch(body.outs, s);
      frags.push({ start: s, outs: [s * 2 + 1] });
    } else if (max > min) {
      for (let i = min; i < max; i++) {
        const body = compileNode(child);
        const s = emit('split', 0, undefined, body.start, -1);
        frags.push({ start: s, outs: body.outs.concat([s * 2 + 1]) });
      }
    }
    if (frags.length === 0) {
      return compileNode({ kind: 'empty' });
    }
    let combined = frags[0];
    for (let i = 1; i < frags.length; i++) {
      patch(combined.outs, frags[i].start);
      combined = { start: combined.start, outs: frags[i].outs };
    }
    return combined;
  };

  const frag = compileNode(ast);
  const matchState = emit('match', 0, undefined, -1, -1);
  patch(frag.outs, matchState);
  return new SafeLinearRegex(nodes, frag.start, ignoreCase);
}
