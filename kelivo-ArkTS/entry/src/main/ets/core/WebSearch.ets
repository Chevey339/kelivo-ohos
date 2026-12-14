import { connection, http } from '@kit.NetworkKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import { util } from '@kit.ArkTS';
import { ApiKeyEntry, SearchConfig, SearchHit, SearchServiceConfig } from './Models';
import { applyProxyToHttpOptions, resolveEffectiveProxy } from './ProxyRuntime';
import { selectApiKey, markKeyError, markKeySuccess } from './KeyPool';
import {
  SearchWireRequest,
  buildSearchRequestSpec,
  extractHtmlReadableText,
  parseSearchResponse
} from './SearchAdapters';
import { readKey } from './Storage';

const MAX_WEB_FETCH_REDIRECTS = 5;

const BLOCKED_EXACT_HOSTS: string[] = [
  'localhost',
  'ip6-localhost',
  'ip6-loopback',
  'metadata',
  'metadata.google.internal',
  'instance-data'
];

const BLOCKED_HOST_SUFFIXES: string[] = [
  '.localhost',
  '.local',
  '.internal',
  '.lan',
  '.home.arpa',
  '.localdomain',
  '.intranet',
  '.corp'
];

interface ParsedFetchUrlParts {
  scheme: string;
  authority: string;
  host: string;
  bareHost: string;
  port: number;
  pathAndQuery: string;
}

export interface ValidatedBinaryFetchResult {
  bytes: Uint8Array;
  contentType: string;
  finalUrl: string;
}

export interface BrowserHeaderPair {
  name: string;
  value: string;
}

export interface ParsedContentType {
  mimeType: string;
  encoding: string;
}

export interface BrowserRedirectStep {
  nextUrl: string;
  nextMethod: string;
  dropBody: boolean;
  sameOrigin: boolean;
  nextHeaders: Record<string, string>;
}

export interface ValidatedBrowserResponse {
  finalUrl: string;
  statusCode: number;
  headers: Array<BrowserHeaderPair>;
  mimeType: string;
  encoding: string;
  body: Uint8Array;
}

function parseIpv4Part(part: string): number {
  if (!part) return -1;
  if (/^0x[0-9a-f]+$/i.test(part)) {
    const val = parseInt(part.slice(2), 16);
    return Number.isFinite(val) && val >= 0 ? val : -1;
  }
  if (/^0[0-7]+$/.test(part)) {
    const val = parseInt(part.slice(1), 8);
    return Number.isFinite(val) && val >= 0 ? val : -1;
  }
  if (/^[0-9]+$/.test(part)) {
    if (part.length > 1 && part.startsWith('0')) {
      // Invalid octal digits like "08" or "09"
      return -1;
    }
    const val = parseInt(part, 10);
    return Number.isFinite(val) && val >= 0 ? val : -1;
  }
  return -1;
}

function isNumericIpv4Candidate(host: string): boolean {
  if (!host) return false;
  const parts = host.split('.');
  if (parts.length < 1 || parts.length > 4) return false;
  for (let i = 0; i < parts.length; i++) {
    const p = parts[i];
    if (!p || !/^(?:0x[0-9a-f]+|[0-9]+)$/i.test(p)) return false;
  }
  return true;
}

function parseIpv4ToUint32(host: string): number | undefined {
  const parts = host.split('.');
  if (parts.length < 1 || parts.length > 4) return undefined;
  const nums: number[] = [];
  for (let i = 0; i < parts.length; i++) {
    const val = parseIpv4Part(parts[i]);
    if (val < 0) return undefined;
    nums.push(val);
  }
  for (let i = 0; i < nums.length - 1; i++) {
    if (nums[i] > 255) return undefined;
  }
  const lastLimit = Math.pow(256, 5 - nums.length) - 1;
  const last = nums[nums.length - 1];
  if (last > lastLimit) return undefined;
  let ip = last;
  for (let i = 0; i < nums.length - 1; i++) {
    ip += nums[i] * Math.pow(256, 3 - i);
  }
  return ip >>> 0;
}

function isPrivateIpv4Uint32(ip: number): boolean {
  const a = (ip >>> 24) & 0xff;
  const b = (ip >>> 16) & 0xff;
  const c = (ip >>> 8) & 0xff;
  if (a === 0 || a === 10 || a === 127) return true;
  if (a === 100 && b >= 64 && b <= 127) return true;
  if (a === 169 && b === 254) return true;
  if (a === 172 && b >= 16 && b <= 31) return true;
  if (a === 192 && b === 0 && (c === 0 || c === 2)) return true;
  if (a === 192 && b === 168) return true;
  if (a === 198 && (b === 18 || b === 19)) return true;
  if (a === 198 && b === 51 && c === 100) return true;
  if (a === 203 && b === 0 && c === 113) return true;
  if (a >= 224) return true;
  return false;
}

function parseIpv6Groups(raw: string): number[] | undefined {
  let clean = raw.trim().toLowerCase();
  if (clean.startsWith('[') && clean.endsWith(']')) {
    clean = clean.slice(1, -1);
  }
  const zoneIdx = clean.indexOf('%');
  if (zoneIdx >= 0) {
    clean = clean.slice(0, zoneIdx);
  }
  if (!clean || !clean.includes(':')) return undefined;

  let working = clean;
  if (working.includes('.')) {
    const lastColon = working.lastIndexOf(':');
    if (lastColon < 0) return undefined;
    const v4Text = working.slice(lastColon + 1);
    const v4 = parseIpv4ToUint32(v4Text);
    if (v4 === undefined) return undefined;
    const hi = ((v4 >>> 16) & 0xffff).toString(16);
    const lo = (v4 & 0xffff).toString(16);
    working = working.slice(0, lastColon + 1) + hi + ':' + lo;
  }

  const dblIdx = working.indexOf('::');
  if (dblIdx >= 0 && working.indexOf('::', dblIdx + 2) >= 0) {
    return undefined;
  }

  const leftRaw = dblIdx >= 0 ? working.slice(0, dblIdx) : working;
  const rightRaw = dblIdx >= 0 ? working.slice(dblIdx + 2) : '';
  const leftParts = leftRaw ? leftRaw.split(':') : [];
  const rightParts = rightRaw ? rightRaw.split(':') : [];

  const parseGroupList = (parts: string[]): number[] | undefined => {
    const out: number[] = [];
    for (let i = 0; i < parts.length; i++) {
      const p = parts[i];
      if (!/^[0-9a-f]{1,4}$/.test(p)) return undefined;
      out.push(parseInt(p, 16));
    }
    return out;
  };

  const left = parseGroupList(leftParts);
  const right = parseGroupList(rightParts);
  if (!left || !right) return undefined;

  if (dblIdx < 0) {
    return left.length === 8 ? left : undefined;
  }
  const missing = 8 - left.length - right.length;
  if (missing < 1) return undefined;
  const groups: number[] = [];
  for (let i = 0; i < left.length; i++) groups.push(left[i]);
  for (let i = 0; i < missing; i++) groups.push(0);
  for (let i = 0; i < right.length; i++) groups.push(right[i]);
  return groups;
}

function isPrivateIpv6Groups(g: number[]): boolean {
  const allZero = g[0] === 0 && g[1] === 0 && g[2] === 0 && g[3] === 0 &&
    g[4] === 0 && g[5] === 0 && g[6] === 0 && g[7] === 0;
  if (allZero) return true;
  const isLoopback = g[0] === 0 && g[1] === 0 && g[2] === 0 && g[3] === 0 &&
    g[4] === 0 && g[5] === 0 && g[6] === 0 && g[7] === 1;
  if (isLoopback) return true;
  // IPv4-mapped ::ffff:0:0/96
  if (g[0] === 0 && g[1] === 0 && g[2] === 0 && g[3] === 0 && g[4] === 0 && g[5] === 0xffff) {
    return isPrivateIpv4Uint32((((g[6] << 16) | g[7]) >>> 0));
  }
  // IPv4-compatible ::/96
  if (g[0] === 0 && g[1] === 0 && g[2] === 0 && g[3] === 0 && g[4] === 0 && g[5] === 0) {
    return isPrivateIpv4Uint32((((g[6] << 16) | g[7]) >>> 0));
  }
  // IPv4-translated ::ffff:0:0:0/96
  if (g[0] === 0 && g[1] === 0 && g[2] === 0 && g[3] === 0 && g[4] === 0xffff && g[5] === 0) {
    return isPrivateIpv4Uint32((((g[6] << 16) | g[7]) >>> 0));
  }
  // NAT64 well-known 64:ff9b::/96
  if (g[0] === 0x0064 && g[1] === 0xff9b && g[2] === 0 && g[3] === 0 && g[4] === 0 && g[5] === 0) {
    return isPrivateIpv4Uint32((((g[6] << 16) | g[7]) >>> 0));
  }
  // NAT64 local-use 64:ff9b:1::/48
  if (g[0] === 0x0064 && g[1] === 0xff9b && g[2] === 0x0001) return true;
  // Discard 100::/64
  if (g[0] === 0x0100 && g[1] === 0 && g[2] === 0 && g[3] === 0) return true;
  // Documentation 2001:db8::/32
  if (g[0] === 0x2001 && g[1] === 0x0db8) return true;
  // Unique Local fc00::/7
  if ((g[0] & 0xfe00) === 0xfc00) return true;
  // Link-local fe80::/10
  if ((g[0] & 0xffc0) === 0xfe80) return true;
  // Deprecated site-local fec0::/10
  if ((g[0] & 0xffc0) === 0xfec0) return true;
  // Multicast ff00::/8
  if ((g[0] & 0xff00) === 0xff00) return true;
  return false;
}

export function isBlockedFetchHost(hostRaw: string): boolean {
  const trimmed = (hostRaw || '').trim().toLowerCase();
  if (!trimmed || /[\s\x00-\x1f\x7f@\/\\]/.test(trimmed)) return true;
  const unbracketed = (trimmed.startsWith('[') && trimmed.endsWith(']'))
    ? trimmed.slice(1, -1)
    : trimmed;
  if (!unbracketed) return true;

  if (unbracketed.includes(':') || unbracketed.includes('%')) {
    const groups = parseIpv6Groups(unbracketed);
    if (!groups) return true;
    return isPrivateIpv6Groups(groups);
  }

  const host = unbracketed.replace(/\.+$/, '');
  if (!host) return true;

  if (isNumericIpv4Candidate(host)) {
    const v4 = parseIpv4ToUint32(host);
    if (v4 === undefined) return true;
    return isPrivateIpv4Uint32(v4);
  }

  for (let i = 0; i < BLOCKED_EXACT_HOSTS.length; i++) {
    if (host === BLOCKED_EXACT_HOSTS[i]) return true;
  }
  for (let i = 0; i < BLOCKED_HOST_SUFFIXES.length; i++) {
    if (host.endsWith(BLOCKED_HOST_SUFFIXES[i])) return true;
  }
  // Reject single-label hostnames (mDNS / local search-domain / LAN hosts)
  if (!host.includes('.')) return true;
  return false;
}

function parseWebFetchUrlParts(rawUrl: string): ParsedFetchUrlParts {
  const trimmed = (rawUrl || '').trim();
  if (!trimmed || /[\s\x00-\x1f\x7f]/.test(trimmed)) {
    throw new Error('请输入有效的 HTTP/HTTPS 网页地址。');
  }
  const schemeMatch = /^(https?):\/\/(.*)$/i.exec(trimmed);
  if (!schemeMatch) {
    throw new Error('网页抓取仅支持 http:// 或 https:// 地址。');
  }
  const scheme = schemeMatch[1].toLowerCase();
  const afterScheme = schemeMatch[2];
  const hashIdx = afterScheme.indexOf('#');
  const withoutFragment = hashIdx >= 0 ? afterScheme.slice(0, hashIdx) : afterScheme;

  let delimIdx = -1;
  for (let i = 0; i < withoutFragment.length; i++) {
    const ch = withoutFragment.charAt(i);
    if (ch === '/' || ch === '?') {
      delimIdx = i;
      break;
    }
  }
  const authority = delimIdx >= 0 ? withoutFragment.slice(0, delimIdx) : withoutFragment;
  const pathAndQuery = delimIdx >= 0 ? withoutFragment.slice(delimIdx) : '';

  if (!authority || authority.includes('@')) {
    throw new Error('网页地址无效或包含不被允许的认证信息。');
  }

  let host = '';
  let hasPort = false;
  let portText = '';
  if (authority.startsWith('[')) {
    const closeIdx = authority.indexOf(']');
    if (closeIdx < 0) {
      throw new Error('网页地址中的 IPv6 主机格式无效。');
    }
    host = authority.slice(0, closeIdx + 1);
    const rest = authority.slice(closeIdx + 1);
    if (rest.length > 0) {
      if (!rest.startsWith(':')) {
        throw new Error('网页地址端口格式无效。');
      }
      hasPort = true;
      portText = rest.slice(1);
    }
  } else {
    const colonIdx = authority.lastIndexOf(':');
    if (colonIdx >= 0) {
      host = authority.slice(0, colonIdx);
      hasPort = true;
      portText = authority.slice(colonIdx + 1);
    } else {
      host = authority;
    }
  }

  if (!host) {
    throw new Error('网页地址缺少有效主机名。');
  }
  let portNum = scheme === 'https' ? 443 : 80;
  if (hasPort) {
    if (!/^\d+$/.test(portText)) {
      throw new Error('网页地址端口格式无效。');
    }
    portNum = parseInt(portText, 10);
    if (!Number.isFinite(portNum) || portNum < 1 || portNum > 65535) {
      throw new Error('网页地址端口超出有效范围 (1-65535)。');
    }
  }
  const bareHost = host.startsWith('[') && host.endsWith(']') ? host.slice(1, -1) : host;

  return {
    scheme,
    authority,
    host,
    bareHost,
    port: portNum,
    pathAndQuery
  };
}

export function validateWebFetchUrl(rawUrl: string): string {
  const parts = parseWebFetchUrlParts(rawUrl);
  if (isBlockedFetchHost(parts.host)) {
    throw new Error('出于安全限制，禁止抓取本机、回环或内网地址: ' + parts.host);
  }
  return parts.scheme + '://' + parts.authority + parts.pathAndQuery;
}

function normalizeDotSegments(path: string): string {
  const rawSegs = path.split('/');
  const out: string[] = [];
  for (let i = 0; i < rawSegs.length; i++) {
    const seg = rawSegs[i];
    if (seg === '' || seg === '.') continue;
    if (seg === '..') {
      if (out.length > 0) out.pop();
      continue;
    }
    out.push(seg);
  }
  const trailingSlash = path.endsWith('/') && out.length > 0 ? '/' : '';
  return '/' + out.join('/') + trailingSlash;
}

export function resolveRedirectUrl(currentUrl: string, locationRaw: string): string {
  const loc = (locationRaw || '').trim();
  if (!loc) {
    throw new Error('抓取网页失败: 重定向目标为空');
  }
  if (/^[a-z][a-z0-9+.-]*:/i.test(loc)) {
    return loc;
  }
  const parts = parseWebFetchUrlParts(currentUrl);
  const origin = parts.scheme + '://' + parts.authority;
  if (loc.startsWith('//')) {
    return parts.scheme + ':' + loc;
  }
  if (loc.startsWith('/')) {
    return origin + loc;
  }
  const qIdx = parts.pathAndQuery.indexOf('?');
  const basePath = (qIdx >= 0 ? parts.pathAndQuery.slice(0, qIdx) : parts.pathAndQuery) || '/';
  if (loc.startsWith('?')) {
    return origin + basePath + loc;
  }
  if (loc.startsWith('#')) {
    return currentUrl;
  }
  const lastSlash = basePath.lastIndexOf('/');
  const baseDir = lastSlash >= 0 ? basePath.slice(0, lastSlash + 1) : '/';
  let locPath = loc;
  let locSuffix = '';
  for (let i = 0; i < loc.length; i++) {
    const ch = loc.charAt(i);
    if (ch === '?' || ch === '#') {
      locPath = loc.slice(0, i);
      locSuffix = loc.slice(i);
      break;
    }
  }
  return origin + normalizeDotSegments(baseDir + locPath) + locSuffix;
}

function extractLocationHeader(headerObj: Object | undefined): string {
  if (!headerObj || typeof headerObj !== 'object') return '';
  const record = headerObj as Record<string, Object>;
  const keys = Object.keys(record);
  for (let i = 0; i < keys.length; i++) {
    if (keys[i].toLowerCase() === 'location') {
      const val = record[keys[i]];
      if (Array.isArray(val)) {
        const arr = val as Object[];
        return arr.length > 0 ? String(arr[0] || '').trim() : '';
      }
      return String(val || '').trim();
    }
  }
  return '';
}

function isRedirectStatus(code: number): boolean {
  return code === 301 || code === 302 || code === 303 || code === 307 || code === 308;
}

function isCanonicalIpLiteral(hostRaw: string): boolean {
  const trimmed = (hostRaw || '').trim().toLowerCase();
  const bare = (trimmed.startsWith('[') && trimmed.endsWith(']'))
    ? trimmed.slice(1, -1)
    : trimmed;
  if (!bare) return false;
  if (bare.includes(':')) {
    return parseIpv6Groups(bare) !== undefined;
  }
  if (!/^(?:0|[1-9]\d{0,2})(?:\.(?:0|[1-9]\d{0,2})){3}$/.test(bare)) {
    return false;
  }
  const parts = bare.split('.');
  for (let i = 0; i < parts.length; i++) {
    const n = parseInt(parts[i], 10);
    if (!Number.isFinite(n) || n < 0 || n > 255) return false;
  }
  return true;
}

export function assertProxyModeFetchAllowed(host: string, targetUrl: string): void {
  const bare = host.startsWith('[') && host.endsWith(']') ? host.slice(1, -1) : host;
  if (isCanonicalIpLiteral(bare)) {
    return;
  }
  // When a global HTTP/SOCKS5 proxy routes this URL, the proxy resolves DNS on its own network.
  // Reject unverified hostnames in proxy mode so a public-looking hostname cannot reach proxy-side private services.
  if (resolveEffectiveProxy(undefined, undefined, targetUrl) !== undefined) {
    throw new Error(
      '出于安全限制，启用全局代理时无法校验代理端域名解析目标，已拦截未验证域名抓取: ' +
      bare +
      '（仅允许公网 IP 字面量或已加入代理 bypass 直连列表的域名）'
    );
  }
}

export function buildPinnedFetchDnsRule(host: string, port: number, ipAddresses: string[]): rcp.StaticDnsRule {
  return {
    host,
    port,
    ipAddresses: ipAddresses.slice()
  };
}

function isIpLiteralHost(hostRaw: string): boolean {
  const bare = hostRaw.startsWith('[') && hostRaw.endsWith(']') ? hostRaw.slice(1, -1) : hostRaw;
  return bare.includes(':') || isNumericIpv4Candidate(bare.replace(/\.+$/, ''));
}

export async function resolveAndValidatePublicIps(host: string, targetUrl: string): Promise<string[]> {
  assertProxyModeFetchAllowed(host, targetUrl);
  const bare = host.startsWith('[') && host.endsWith(']') ? host.slice(1, -1) : host;
  if (isIpLiteralHost(bare)) {
    return [bare];
  }
  let addresses: connection.NetAddress[] = [];
  try {
    addresses = await connection.getAddressesByName(bare);
  } catch (err) {
    const msg = (err as Error)?.message || String(err);
    throw new Error('域名解析校验失败，已取消抓取: ' + bare + ' (' + msg + ')');
  }
  if (!addresses || addresses.length === 0) {
    throw new Error('未解析到目标域名的有效公网地址，已取消抓取: ' + bare);
  }
  const validated: string[] = [];
  for (let i = 0; i < addresses.length; i++) {
    const ip = (addresses[i]?.address || '').trim();
    if (!ip || isBlockedFetchHost(ip)) {
      throw new Error('出于安全限制，目标域名解析到了本机或内网地址: ' + bare);
    }
    if (!validated.includes(ip)) {
      validated.push(ip);
    }
  }
  if (validated.length === 0) {
    throw new Error('未解析到目标域名的有效公网地址，已取消抓取: ' + bare);
  }
  return validated;
}

async function assertHostResolvesPublic(host: string, targetUrl: string): Promise<void> {
  await resolveAndValidatePublicIps(host, targetUrl);
}

interface SingleHopRawResponse {
  statusCode: number;
  headers: Object;
  textBody?: string;
  binaryBody?: Uint8Array;
}

function extractHeaderValue(headerObj: Object | undefined, targetLowerName: string): string {
  if (!headerObj || typeof headerObj !== 'object') return '';
  const record = headerObj as Record<string, Object>;
  const keys = Object.keys(record);
  for (let i = 0; i < keys.length; i++) {
    if (keys[i].toLowerCase() === targetLowerName) {
      const val = record[keys[i]];
      if (Array.isArray(val)) {
        const arr = val as Object[];
        return arr.length > 0 ? String(arr[0] || '').trim() : '';
      }
      return String(val || '').trim();
    }
  }
  return '';
}

export function parseDeclaredContentLength(headers: Object | undefined): number {
  const raw = extractHeaderValue(headers, 'content-length');
  if (!raw || !/^\d+$/.test(raw)) {
    return -1;
  }
  const n = parseInt(raw, 10);
  if (!Number.isFinite(n) || n < 0) {
    return -1;
  }
  return n;
}

export class BoundedByteAccumulator {
  private readonly maxBytes: number;
  private chunks: Uint8Array[] = [];
  private size: number = 0;
  private exceeded: boolean = false;

  constructor(maxBytes: number) {
    this.maxBytes = Math.max(0, Math.floor(maxBytes));
  }

  append(chunk: Uint8Array): boolean {
    if (this.exceeded) {
      return false;
    }
    if (chunk.byteLength === 0) {
      return true;
    }
    if (this.size + chunk.byteLength > this.maxBytes) {
      this.exceeded = true;
      this.chunks = [];
      this.size = 0;
      return false;
    }
    // Copy incoming chunk so transport buffer reuse cannot corrupt accumulated data
    const copy = new Uint8Array(chunk.byteLength);
    copy.set(chunk);
    this.chunks.push(copy);
    this.size += copy.byteLength;
    return true;
  }

  isExceeded(): boolean {
    return this.exceeded;
  }

  totalBytes(): number {
    return this.size;
  }

  toUint8Array(): Uint8Array {
    if (this.size === 0) {
      return new Uint8Array(0);
    }
    const merged = new Uint8Array(this.size);
    let offset = 0;
    for (let i = 0; i < this.chunks.length; i++) {
      merged.set(this.chunks[i], offset);
      offset += this.chunks[i].byteLength;
    }
    return merged;
  }
}

async function executeRcpBoundedFetch(
  currentUrl: string,
  method: string,
  hdrs: rcp.RequestHeaders,
  dnsCfg: rcp.DnsConfiguration | undefined,
  bodyBuf: ArrayBuffer | undefined,
  transferTimeoutMs: number,
  maxBytes: number,
  limitErrorMsg: string
): Promise<SingleHopRawResponse> {
  const acc = new BoundedByteAccumulator(maxBytes);
  let sizeExceeded = false;
  let activeReq: rcp.Request | undefined = undefined;
  const upperMethod = method.toUpperCase();

  const session = rcp.createSession({
    requestConfiguration: {
      dns: dnsCfg,
      transfer: {
        autoRedirect: false,
        timeout: { connectMs: 12000, transferMs: transferTimeoutMs }
      },
      proxy: 'no-proxy',
      tracing: {
        httpEventsHandler: {
          onHeaderReceive: (headers: rcp.ResponseHeaders): void => {
            if (upperMethod === 'HEAD') {
              return;
            }
            const declared = parseDeclaredContentLength(headers as Object);
            if (declared > maxBytes) {
              sizeExceeded = true;
              try {
                if (activeReq) {
                  session.cancel(activeReq);
                } else {
                  session.cancel();
                }
              } catch (_) {}
            }
          },
          onDataReceive: (incomingData: ArrayBuffer): number => {
            const len = incomingData.byteLength;
            if (sizeExceeded) {
              return len;
            }
            if (!acc.append(new Uint8Array(incomingData))) {
              sizeExceeded = true;
              try {
                if (activeReq) {
                  session.cancel(activeReq);
                } else {
                  session.cancel();
                }
              } catch (_) {}
            }
            return len;
          }
        }
      }
    }
  });
  try {
    const req = bodyBuf !== undefined
      ? new rcp.Request(currentUrl, upperMethod as rcp.HttpMethod, hdrs, bodyBuf)
      : new rcp.Request(currentUrl, upperMethod as rcp.HttpMethod, hdrs);
    activeReq = req;
    let resp: rcp.Response;
    try {
      resp = await session.fetch(req);
    } catch (err) {
      if (sizeExceeded || acc.isExceeded()) {
        throw new Error(limitErrorMsg);
      }
      throw err as Error;
    }
    if (sizeExceeded || acc.isExceeded()) {
      throw new Error(limitErrorMsg);
    }
    if (upperMethod !== 'HEAD') {
      const declared = parseDeclaredContentLength(resp.headers as Object);
      if (declared > maxBytes) {
        throw new Error(limitErrorMsg);
      }
    }
    let bin: Uint8Array;
    if (acc.totalBytes() > 0) {
      bin = acc.toUint8Array();
    } else if (resp.body && resp.body.byteLength > 0) {
      if (resp.body.byteLength > maxBytes) {
        throw new Error(limitErrorMsg);
      }
      bin = new Uint8Array(resp.body);
    } else {
      bin = new Uint8Array(0);
    }
    return { statusCode: resp.statusCode, headers: resp.headers as Object, binaryBody: bin };
  } finally {
    session.close();
  }
}

async function executeValidatedSingleHop(
  currentUrl: string,
  parts: ParsedFetchUrlParts,
  validatedIps: string[],
  expectBinary: boolean,
  maxBytes: number,
  extraHeaders?: Record<string, string>
): Promise<SingleHopRawResponse> {
  const limitErr = (expectBinary ? '下载内容超过大小限制 (' : '响应内容超过大小限制 (') +
    Math.round(maxBytes / (1024 * 1024)) + ' MB)';

  if (!isIpLiteralHost(parts.host)) {
    // Pin the exact pre-validated public IP(s) via RCP StaticDnsRule and stream chunks with an
    // incremental byte cap so oversized responses are aborted before buffering in memory.
    const hdrs: rcp.RequestHeaders = {
      'user-agent': 'Mozilla/5.0 (HarmonyOS; kelivo/1.0)',
      'accept': expectBinary ? '*/*' : 'text/html,application/xhtml+xml,text/plain,application/json,*/*'
    };
    if (extraHeaders) {
      const ek = Object.keys(extraHeaders);
      for (let i = 0; i < ek.length; i++) {
        hdrs[ek[i].toLowerCase()] = extraHeaders[ek[i]];
      }
    }
    const dnsCfg: rcp.DnsConfiguration = {
      dnsRules: [buildPinnedFetchDnsRule(parts.bareHost, parts.port, validatedIps)],
      happyEyeballOnDnsRule: true
    };
    const rawResp = await executeRcpBoundedFetch(
      currentUrl,
      'GET',
      hdrs,
      dnsCfg,
      undefined,
      expectBinary ? 60000 : 20000,
      maxBytes,
      limitErr
    );
    if (expectBinary) {
      return rawResp;
    }
    const bin = rawResp.binaryBody || new Uint8Array(0);
    const txt = util.TextDecoder.create('utf-8', { fatal: false }).decodeToString(bin);
    return { statusCode: rawResp.statusCode, headers: rawResp.headers, textBody: txt };
  }

  // Canonical public IP literal (no DNS resolution on client or proxy): http supports both HTTP & SOCKS5 proxies.
  const req = http.createHttp();
  try {
    const opts = buildWebFetchHttpOptions(currentUrl);
    opts.maxLimit = maxBytes;
    if (extraHeaders) {
      const merged: Record<string, string> = {};
      const baseHdrs = opts.header as Record<string, string>;
      if (baseHdrs) {
        const bk = Object.keys(baseHdrs);
        for (let i = 0; i < bk.length; i++) merged[bk[i]] = baseHdrs[bk[i]];
      }
      const ek = Object.keys(extraHeaders);
      for (let i = 0; i < ek.length; i++) merged[ek[i]] = extraHeaders[ek[i]];
      opts.header = merged;
    }
    if (expectBinary) {
      opts.expectDataType = http.HttpDataType.ARRAY_BUFFER;
      opts.readTimeout = 60000;
    }
    const response = await req.request(currentUrl, opts);
    if (expectBinary) {
      const bin = response.result instanceof ArrayBuffer
        ? new Uint8Array(response.result)
        : new Uint8Array(0);
      if (bin.length > maxBytes) {
        throw new Error(limitErr);
      }
      return { statusCode: response.responseCode, headers: response.header as Object, binaryBody: bin };
    }
    const textBody = String(response.result || '');
    if (textBody.length > maxBytes) {
      throw new Error(limitErr);
    }
    return { statusCode: response.responseCode, headers: response.header as Object, textBody };
  } finally {
    req.destroy();
  }
}

export function buildSearchHttpOptions(spec: SearchWireRequest): http.HttpRequestOptions {
  const opts: http.HttpRequestOptions = {
    method: spec.method === 'POST' ? http.RequestMethod.POST : http.RequestMethod.GET,
    header: spec.headers,
    expectDataType: http.HttpDataType.STRING,
    usingCache: false,
    readTimeout: 20000,
    connectTimeout: 12000,
    maxRedirects: 0
  };
  if (spec.method === 'POST' && spec.body) opts.extraData = spec.body;
  applyProxyToHttpOptions(opts, spec.url);
  return opts;
}

export function buildWebFetchHttpOptions(cleanUrl: string): http.HttpRequestOptions {
  const validatedUrl = validateWebFetchUrl(cleanUrl);
  const parts = parseWebFetchUrlParts(validatedUrl);
  assertProxyModeFetchAllowed(parts.host, validatedUrl);
  const opts: http.HttpRequestOptions = {
    method: http.RequestMethod.GET,
    header: {
      'User-Agent': 'Mozilla/5.0 (HarmonyOS; kelivo/1.0)',
      'Accept': 'text/html,application/xhtml+xml,text/plain,application/json,*/*'
    },
    expectDataType: http.HttpDataType.STRING,
    usingCache: false,
    readTimeout: 20000,
    connectTimeout: 12000,
    maxRedirects: 0
  };
  applyProxyToHttpOptions(opts, validatedUrl);
  return opts;
}

export class WebSearch {
  private request?: http.HttpRequest;
  stop(): void { this.request?.destroy(); this.request = undefined; }

  async find(config: SearchConfig, key: string, query: string): Promise<SearchHit[]> {
    const svc: SearchServiceConfig = {
      id: 'legacy',
      kind: config.kind,
      name: config.kind,
      endpoint: config.endpoint,
      apiKeys: [],
      keyStrategy: 'round_robin',
      maxResults: 5,
      enabled: true,
      mode: 'pre_search',
      webFetchEnabled: false
    };
    return this.findWithService(svc, key, query);
  }

  async findWithService(service: SearchServiceConfig, fallbackKey: string, query: string): Promise<SearchHit[]> {
    let chosen: ApiKeyEntry | undefined = undefined;
    let apiKey = fallbackKey;
    if (service.apiKeys && service.apiKeys.length > 0) {
      chosen = selectApiKey('search-' + service.id, service.apiKeys, service.keyStrategy || 'round_robin');
      if (chosen) apiKey = await readKey(chosen.secretRef);
    }

    const spec = buildSearchRequestSpec(service, apiKey, query);
    const req = http.createHttp();
    this.request = req;
    try {
      const opts = buildSearchHttpOptions(spec);
      const response = await req.request(spec.url, opts);
      if (response.responseCode < 200 || response.responseCode >= 300) {
        if (chosen) service.apiKeys = markKeyError(service.apiKeys, chosen.id, response.responseCode);
        throw new Error('搜索服务返回 HTTP ' + response.responseCode);
      }
      if (chosen) service.apiKeys = markKeySuccess(service.apiKeys, chosen.id);
      return parseSearchResponse(spec.parserKind, response.result as string, service.maxResults || 5);
    } finally {
      req.destroy();
      if (this.request === req) this.request = undefined;
    }
  }
}

export async function fetchWebPage(url: string, maxChars: number = 8000, offset: number = 0): Promise<string> {
  let currentUrl = validateWebFetchUrl(url);
  for (let hop = 0; hop <= MAX_WEB_FETCH_REDIRECTS; hop++) {
    const parts = parseWebFetchUrlParts(currentUrl);
    const validatedIps = await resolveAndValidatePublicIps(parts.host, currentUrl);
    const hopResp = await executeValidatedSingleHop(currentUrl, parts, validatedIps, false, 10 * 1024 * 1024);
    if (isRedirectStatus(hopResp.statusCode)) {
      if (hop >= MAX_WEB_FETCH_REDIRECTS) {
        throw new Error('抓取网页失败: 重定向次数超过上限 (' + MAX_WEB_FETCH_REDIRECTS + ')');
      }
      const loc = extractLocationHeader(hopResp.headers);
      if (!loc) {
        throw new Error('抓取网页失败: 重定向响应缺少 Location 头');
      }
      const nextRaw = resolveRedirectUrl(currentUrl, loc);
      currentUrl = validateWebFetchUrl(nextRaw);
      continue;
    }
    if (hopResp.statusCode < 200 || hopResp.statusCode >= 300) {
      throw new Error('抓取网页失败: HTTP ' + hopResp.statusCode);
    }
    const raw = hopResp.textBody || '';
    const contentType = extractHeaderValue(hopResp.headers, 'content-type').toLowerCase();
    const readable = (contentType.includes('html') || /^\s*<!doctype|^\s*<html/i.test(raw))
      ? extractHtmlReadableText(raw)
      : raw;
    const start = Math.max(0, offset);
    const slice = readable.slice(start, start + Math.max(500, maxChars));
    const hasMore = start + slice.length < readable.length;
    return slice + (hasMore ? '\n\n[已截断，总长度 ' + readable.length + ' 字符，可使用 offset=' + (start + slice.length) + ' 继续读取]' : '');
  }
  throw new Error('抓取网页失败: 重定向次数超过上限');
}

export async function fetchValidatedBinaryResource(
  url: string,
  maxBytes: number = 50 * 1024 * 1024,
  allowedContentTypePrefixes: string[] = ['image/', 'video/', 'audio/', 'application/octet-stream'],
  extraHeaders?: Record<string, string>
): Promise<ValidatedBinaryFetchResult> {
  let currentUrl = validateWebFetchUrl(url);
  const initialParts = parseWebFetchUrlParts(currentUrl);
  const initialOrigin = initialParts.scheme + '://' + initialParts.authority;
  for (let hop = 0; hop <= MAX_WEB_FETCH_REDIRECTS; hop++) {
    const parts = parseWebFetchUrlParts(currentUrl);
    const validatedIps = await resolveAndValidatePublicIps(parts.host, currentUrl);
    const sameOrigin = (parts.scheme + '://' + parts.authority) === initialOrigin;
    const hopResp = await executeValidatedSingleHop(
      currentUrl,
      parts,
      validatedIps,
      true,
      maxBytes,
      sameOrigin ? extraHeaders : undefined
    );
    if (isRedirectStatus(hopResp.statusCode)) {
      if (hop >= MAX_WEB_FETCH_REDIRECTS) {
        throw new Error('下载资源失败: 重定向次数超过上限 (' + MAX_WEB_FETCH_REDIRECTS + ')');
      }
      const loc = extractLocationHeader(hopResp.headers);
      if (!loc) {
        throw new Error('下载资源失败: 重定向响应缺少 Location 头');
      }
      const nextRaw = resolveRedirectUrl(currentUrl, loc);
      currentUrl = validateWebFetchUrl(nextRaw);
      continue;
    }
    if (hopResp.statusCode < 200 || hopResp.statusCode >= 300) {
      throw new Error('下载资源失败: HTTP ' + hopResp.statusCode);
    }
    const contentType = extractHeaderValue(hopResp.headers, 'content-type').toLowerCase().split(';')[0].trim();
    if (allowedContentTypePrefixes.length > 0 && contentType.length > 0) {
      let okType = false;
      for (let i = 0; i < allowedContentTypePrefixes.length; i++) {
        if (contentType.startsWith(allowedContentTypePrefixes[i])) {
          okType = true;
          break;
        }
      }
      if (!okType) {
        throw new Error('下载资源的内容类型不符合预期: ' + contentType);
      }
    }
    const bytes = hopResp.binaryBody || new Uint8Array(0);
    if (bytes.length === 0) {
      throw new Error('下载资源内容为空');
    }
    return { bytes, contentType, finalUrl: currentUrl };
  }
  throw new Error('下载资源失败: 重定向次数超过上限');
}

const SKIPPED_BROWSER_REQ_HEADERS: string[] = [
  'host',
  'content-length',
  'connection',
  'keep-alive',
  'transfer-encoding',
  'upgrade',
  'proxy-connection',
  'te',
  'accept-encoding'
];

const SENSITIVE_BROWSER_REQ_HEADERS: string[] = [
  'authorization',
  'cookie',
  'proxy-authorization'
];

const SKIPPED_BROWSER_RESP_HEADERS: string[] = [
  'content-encoding',
  'transfer-encoding',
  'content-length',
  'connection',
  'keep-alive',
  'upgrade'
];

const ALLOWED_BROWSER_METHODS: string[] = [
  'GET',
  'HEAD',
  'POST',
  'PUT',
  'DELETE',
  'PATCH',
  'OPTIONS'
];

export function normalizeBrowserRequestHeaders(
  rawHeaders: Array<BrowserHeaderPair>,
  stripSensitive: boolean = false
): Record<string, string> {
  const out: Record<string, string> = {};
  for (let i = 0; i < rawHeaders.length; i++) {
    const key = (rawHeaders[i].name || '').trim().toLowerCase();
    if (!key || /[\r\n\0]/.test(key)) continue;
    if (SKIPPED_BROWSER_REQ_HEADERS.includes(key)) continue;
    if (stripSensitive && SENSITIVE_BROWSER_REQ_HEADERS.includes(key)) continue;
    const val = (rawHeaders[i].value || '').replace(/[\r\n\0]+/g, ' ').trim();
    out[key] = val;
  }
  return out;
}

export function parseContentTypeHeader(rawContentType: string): ParsedContentType {
  const raw = (rawContentType || '').trim();
  if (!raw) {
    return { mimeType: 'application/octet-stream', encoding: '' };
  }
  const segs = raw.split(';');
  const mimeType = (segs[0] || '').trim().toLowerCase() || 'application/octet-stream';
  let encoding = '';
  for (let i = 1; i < segs.length; i++) {
    const part = segs[i].trim();
    const m = /^charset\s*=\s*"?([^";\s]+)"?/i.exec(part);
    if (m && m[1]) {
      encoding = m[1].trim().toLowerCase();
      break;
    }
  }
  if (!encoding && (
    mimeType.startsWith('text/') ||
    mimeType === 'application/json' ||
    mimeType === 'application/javascript' ||
    mimeType === 'application/xml' ||
    mimeType === 'application/xhtml+xml' ||
    mimeType.endsWith('+xml') ||
    mimeType.endsWith('+json')
  )) {
    encoding = 'utf-8';
  }
  return { mimeType, encoding };
}

export function filterForwardedResponseHeaders(rawHeaders: Object | undefined): Array<BrowserHeaderPair> {
  const out: Array<BrowserHeaderPair> = [];
  if (!rawHeaders || typeof rawHeaders !== 'object') {
    return out;
  }
  const record = rawHeaders as Record<string, Object>;
  const keys = Object.keys(record);
  for (let i = 0; i < keys.length; i++) {
    const rawKey = keys[i];
    const lowerKey = rawKey.toLowerCase();
    if (!lowerKey || SKIPPED_BROWSER_RESP_HEADERS.includes(lowerKey)) continue;
    const val = record[rawKey];
    if (Array.isArray(val)) {
      const arr = val as Object[];
      for (let j = 0; j < arr.length; j++) {
        const s = String(arr[j] || '').replace(/[\r\n\0]+/g, ' ').trim();
        if (s.length > 0) {
          out.push({ name: rawKey, value: s });
        }
      }
    } else if (val !== undefined && val !== null) {
      const s = String(val).replace(/[\r\n\0]+/g, ' ').trim();
      if (s.length > 0) {
        out.push({ name: rawKey, value: s });
      }
    }
  }
  return out;
}

export function computeBrowserRedirectStep(
  currentUrl: string,
  method: string,
  statusCode: number,
  locationHeader: string,
  headers: Record<string, string>,
  hasBody: boolean
): BrowserRedirectStep {
  const curParts = parseWebFetchUrlParts(currentUrl);
  const nextRaw = resolveRedirectUrl(currentUrl, locationHeader);
  const nextUrl = validateWebFetchUrl(nextRaw);
  const nextParts = parseWebFetchUrlParts(nextUrl);
  const sameOrigin = (curParts.scheme + '://' + curParts.authority) === (nextParts.scheme + '://' + nextParts.authority);

  const upperMethod = (method || 'GET').toUpperCase();
  const downgradeToGet =
    (statusCode === 303 && upperMethod !== 'GET' && upperMethod !== 'HEAD') ||
    ((statusCode === 301 || statusCode === 302) && upperMethod === 'POST');
  const nextMethod = downgradeToGet ? 'GET' : upperMethod;
  const dropBody = downgradeToGet || !hasBody;

  const nextHeaders: Record<string, string> = {};
  const keys = Object.keys(headers);
  for (let i = 0; i < keys.length; i++) {
    const k = keys[i];
    const lk = k.toLowerCase();
    if (!sameOrigin && SENSITIVE_BROWSER_REQ_HEADERS.includes(lk)) continue;
    if (downgradeToGet && lk === 'content-type') continue;
    nextHeaders[lk] = headers[k];
  }
  return {
    nextUrl,
    nextMethod,
    dropBody,
    sameOrigin,
    nextHeaders
  };
}

export const BROWSER_NO_WEBSOCKET_CSP = 'connect-src http: https: data: blob:';
const BROWSER_NO_WEBSOCKET_CSP_META =
  '<meta http-equiv="Content-Security-Policy" content="' + BROWSER_NO_WEBSOCKET_CSP + '">';

export function mergeBrowserSecurityCspHeaders(headers: Array<BrowserHeaderPair>): Array<BrowserHeaderPair> {
  const out: Array<BrowserHeaderPair> = [];
  const existingPolicies: string[] = [];
  for (let i = 0; i < headers.length; i++) {
    const h = headers[i];
    if (h.name.toLowerCase() === 'content-security-policy') {
      const clean = h.value.replace(/[\r\n\0]+/g, ' ').replace(/,+\s*$/, '').trim();
      if (clean.length > 0) {
        existingPolicies.push(clean);
      }
    } else {
      out.push(h);
    }
  }
  existingPolicies.push(BROWSER_NO_WEBSOCKET_CSP);
  out.push({
    name: 'Content-Security-Policy',
    value: existingPolicies.join(', ')
  });
  return out;
}

export function injectBrowserNoWebSocketCspMeta(html: string): string {
  const src = html || '';
  if (src.indexOf(BROWSER_NO_WEBSOCKET_CSP_META) >= 0) {
    return src;
  }
  const headMatch = /<head(?:\s[^>]*)?>/i.exec(src);
  if (headMatch) {
    const insertAt = headMatch.index + headMatch[0].length;
    return src.slice(0, insertAt) + BROWSER_NO_WEBSOCKET_CSP_META + src.slice(insertAt);
  }
  const htmlMatch = /<html(?:\s[^>]*)?>/i.exec(src);
  if (htmlMatch) {
    const insertAt = htmlMatch.index + htmlMatch[0].length;
    return src.slice(0, insertAt) + '<head>' + BROWSER_NO_WEBSOCKET_CSP_META + '</head>' + src.slice(insertAt);
  }
  return BROWSER_NO_WEBSOCKET_CSP_META + src;
}

function mapHttpRequestMethod(method: string): http.RequestMethod {
  switch (method) {
    case 'HEAD': return http.RequestMethod.HEAD;
    case 'POST': return http.RequestMethod.POST;
    case 'PUT': return http.RequestMethod.PUT;
    case 'DELETE': return http.RequestMethod.DELETE;
    case 'OPTIONS': return http.RequestMethod.OPTIONS;
    default: return http.RequestMethod.GET;
  }
}

async function executeValidatedBrowserHop(
  currentUrl: string,
  parts: ParsedFetchUrlParts,
  validatedIps: string[],
  method: string,
  headers: Record<string, string>,
  body: Uint8Array | undefined,
  maxBytes: number
): Promise<SingleHopRawResponse> {
  const limitErr = '响应内容超过大小限制 (' + Math.round(maxBytes / (1024 * 1024)) + ' MB)';
  const useRcp = !isIpLiteralHost(parts.host) ||
    (method === 'PATCH' && resolveEffectiveProxy(undefined, undefined, currentUrl) === undefined);

  if (useRcp) {
    const hdrs: rcp.RequestHeaders = {
      'user-agent': 'Mozilla/5.0 (HarmonyOS; kelivo/1.0)'
    };
    const hk = Object.keys(headers);
    for (let i = 0; i < hk.length; i++) {
      hdrs[hk[i].toLowerCase()] = headers[hk[i]];
    }
    const dnsCfg: rcp.DnsConfiguration | undefined = !isIpLiteralHost(parts.host)
      ? {
        dnsRules: [buildPinnedFetchDnsRule(parts.bareHost, parts.port, validatedIps)],
        happyEyeballOnDnsRule: true
      }
      : undefined;
    const bodyBuf: ArrayBuffer | undefined = (body && body.byteLength > 0)
      ? body.buffer.slice(body.byteOffset, body.byteOffset + body.byteLength)
      : undefined;
    return executeRcpBoundedFetch(
      currentUrl,
      method,
      hdrs,
      dnsCfg,
      bodyBuf,
      25000,
      maxBytes,
      limitErr
    );
  }

  if (method === 'PATCH') {
    throw new Error('当前全局代理模式下暂不支持对公网 IP 发起 PATCH 请求');
  }
  const req = http.createHttp();
  try {
    const opts = buildWebFetchHttpOptions(currentUrl);
    opts.method = mapHttpRequestMethod(method);
    opts.expectDataType = http.HttpDataType.ARRAY_BUFFER;
    opts.maxLimit = maxBytes;
    opts.readTimeout = 25000;
    const merged: Record<string, string> = {
      'user-agent': 'Mozilla/5.0 (HarmonyOS; kelivo/1.0)'
    };
    const hk = Object.keys(headers);
    for (let i = 0; i < hk.length; i++) {
      merged[hk[i].toLowerCase()] = headers[hk[i]];
    }
    opts.header = merged;
    if (body && body.byteLength > 0) {
      opts.extraData = body.buffer.slice(body.byteOffset, body.byteOffset + body.byteLength);
    }
    const response = await req.request(currentUrl, opts);
    const bin = response.result instanceof ArrayBuffer
      ? new Uint8Array(response.result)
      : new Uint8Array(0);
    if (bin.length > maxBytes) {
      throw new Error(limitErr);
    }
    return { statusCode: response.responseCode, headers: response.header as Object, binaryBody: bin };
  } finally {
    req.destroy();
  }
}

export async function fetchValidatedBrowserResource(
  url: string,
  method: string = 'GET',
  reqHeaders: Array<BrowserHeaderPair> = [],
  bodyBytes?: Uint8Array,
  maxBytes: number = 15 * 1024 * 1024
): Promise<ValidatedBrowserResponse> {
  let currentUrl = validateWebFetchUrl(url);
  let hopMethod = (method || 'GET').trim().toUpperCase();
  if (!ALLOWED_BROWSER_METHODS.includes(hopMethod)) {
    throw new Error('出于安全限制，浏览器不支持的 HTTP 方法: ' + hopMethod);
  }
  let hopHeaders = normalizeBrowserRequestHeaders(reqHeaders, false);
  let hopBody: Uint8Array | undefined = bodyBytes;

  for (let hop = 0; hop <= MAX_WEB_FETCH_REDIRECTS; hop++) {
    const parts = parseWebFetchUrlParts(currentUrl);
    const validatedIps = await resolveAndValidatePublicIps(parts.host, currentUrl);
    const hopResp = await executeValidatedBrowserHop(
      currentUrl,
      parts,
      validatedIps,
      hopMethod,
      hopHeaders,
      hopBody,
      maxBytes
    );
    if (isRedirectStatus(hopResp.statusCode)) {
      if (hop >= MAX_WEB_FETCH_REDIRECTS) {
        throw new Error('页面导航失败: 重定向次数超过上限 (' + MAX_WEB_FETCH_REDIRECTS + ')');
      }
      const loc = extractLocationHeader(hopResp.headers);
      if (!loc) {
        throw new Error('页面导航失败: 重定向响应缺少 Location 头');
      }
      const step = computeBrowserRedirectStep(
        currentUrl,
        hopMethod,
        hopResp.statusCode,
        loc,
        hopHeaders,
        hopBody !== undefined && hopBody.byteLength > 0
      );
      currentUrl = step.nextUrl;
      hopMethod = step.nextMethod;
      hopHeaders = step.nextHeaders;
      if (step.dropBody) {
        hopBody = undefined;
      }
      continue;
    }
    const rawCt = extractHeaderValue(hopResp.headers, 'content-type');
    const parsedCt = parseContentTypeHeader(rawCt);
    const body = hopResp.binaryBody || new Uint8Array(0);
    let mimeType = parsedCt.mimeType;
    let encoding = parsedCt.encoding;
    if (!rawCt && body.byteLength > 0) {
      const head = util.TextDecoder.create('utf-8', { fatal: false }).decodeToString(
        body.subarray(0, Math.min(256, body.byteLength))
      );
      if (/^\s*<!doctype|^\s*<html/i.test(head)) {
        mimeType = 'text/html';
        encoding = 'utf-8';
      }
    }
    return {
      finalUrl: currentUrl,
      statusCode: hopResp.statusCode,
      headers: mergeBrowserSecurityCspHeaders(filterForwardedResponseHeaders(hopResp.headers)),
      mimeType,
      encoding,
      body
    };
  }
  throw new Error('页面导航失败: 重定向次数超过上限');
}
