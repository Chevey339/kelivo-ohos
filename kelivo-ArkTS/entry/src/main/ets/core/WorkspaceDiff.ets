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

export function matchSimpleGlob(relPath: string, pattern: string): boolean {
  const cleanPattern = pattern.trim().replace(/\\/g, '/');
  if (cleanPattern.length === 0 || cleanPattern === '*' || cleanPattern === '**' || cleanPattern === '**/*') {
    return true;
  }
  let reStr = '^';
  let i = 0;
  while (i < cleanPattern.length) {
    const ch = cleanPattern.charAt(i);
    if (ch === '*') {
      if (i + 1 < cleanPattern.length && cleanPattern.charAt(i + 1) === '*') {
        if (i + 2 < cleanPattern.length && cleanPattern.charAt(i + 2) === '/') {
          reStr += '(?:.*/)?';
          i += 3;
        } else {
          reStr += '.*';
          i += 2;
        }
      } else {
        reStr += '[^/]*';
        i += 1;
      }
    } else if (ch === '?') {
      reStr += '[^/]';
      i += 1;
    } else if ('\\^$.|+()[]{}'.indexOf(ch) >= 0) {
      reStr += '\\' + ch;
      i += 1;
    } else {
      reStr += ch;
      i += 1;
    }
  }
  reStr += '$';
  try {
    return new RegExp(reStr, 'i').test(relPath.replace(/\\/g, '/'));
  } catch (_) {
    return relPath.indexOf(pattern) >= 0;
  }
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
