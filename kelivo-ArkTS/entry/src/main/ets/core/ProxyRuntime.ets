import { http } from '@kit.NetworkKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import { ProxyConfig, extractUrlHost, normalizeProxyConfig } from './Models';

export interface ResolvedProxySelection {
  proxy: ProxyConfig;
  password: string;
  source: 'provider' | 'global';
}

let globalHttpProxyConfig: ProxyConfig | undefined = undefined;
let globalHttpProxyPassword: string = '';

export function setGlobalHttpProxy(proxy?: ProxyConfig, password: string = ''): void {
  globalHttpProxyConfig = proxy ? normalizeProxyConfig(proxy, true) : undefined;
  globalHttpProxyPassword = password || '';
}

export function getGlobalHttpProxy(): ProxyConfig | undefined {
  return globalHttpProxyConfig;
}

function normalizeBypassHost(host: string): string {
  let h = host.trim().toLowerCase();
  if (h.startsWith('[') && h.endsWith(']') && h.length > 2) {
    h = h.slice(1, h.length - 1);
  }
  const zoneIdx = h.indexOf('%');
  if (zoneIdx > 0) {
    h = h.slice(0, zoneIdx);
  }
  if (h.endsWith('.')) {
    h = h.slice(0, h.length - 1);
  }
  return h;
}

function parseIpv4Uint32(ip: string): number | undefined {
  const parts = ip.split('.');
  if (parts.length !== 4) return undefined;
  let value = 0;
  for (let i = 0; i < 4; i++) {
    if (!/^\d{1,3}$/.test(parts[i])) return undefined;
    const oct = Number(parts[i]);
    if (!Number.isInteger(oct) || oct < 0 || oct > 255) return undefined;
    value = ((value * 256) + oct) >>> 0;
  }
  return value;
}

export function shouldBypassProxy(urlOrHost: string, bypassRules?: string): boolean {
  if (!bypassRules || bypassRules.trim().length === 0) return false;
  const rawHost = urlOrHost.includes('://') || urlOrHost.includes('/')
    ? extractUrlHost(urlOrHost)
    : urlOrHost;
  const h = normalizeBypassHost(rawHost);
  if (!h) return false;

  const rules = bypassRules.split(/[,;\s]+/);
  const hIpv4 = parseIpv4Uint32(h);
  for (let i = 0; i < rules.length; i++) {
    const r = rules[i].trim().toLowerCase();
    if (!r) continue;
    if (r === '*') return true;
    const slashIdx = r.indexOf('/');
    if (slashIdx > 0 && hIpv4 !== undefined) {
      const netStr = r.slice(0, slashIdx);
      const prefixStr = r.slice(slashIdx + 1);
      const netIp = parseIpv4Uint32(netStr);
      const prefix = /^\d+$/.test(prefixStr) ? Number(prefixStr) : -1;
      if (netIp !== undefined && prefix >= 0 && prefix <= 32) {
        const mask = prefix === 0 ? 0 : ((0xFFFFFFFF << (32 - prefix)) >>> 0);
        if (((hIpv4 & mask) >>> 0) === ((netIp & mask) >>> 0)) {
          return true;
        }
        continue;
      }
    }
    if (r.startsWith('*.') && r.length > 2) {
      const suffix = normalizeBypassHost(r.slice(2));
      if (suffix && (h === suffix || h.endsWith('.' + suffix))) {
        return true;
      }
      continue;
    }
    if (r.startsWith('.') && r.length > 1) {
      const suffix = normalizeBypassHost(r.slice(1));
      if (suffix && (h === suffix || h.endsWith('.' + suffix))) {
        return true;
      }
      continue;
    }
    if (normalizeBypassHost(r) === h) {
      return true;
    }
  }
  return false;
}

export function parseProxyExclusionList(bypassRules?: string): string[] {
  if (!bypassRules || bypassRules.trim().length === 0) return [];
  const out: string[] = [];
  const rules = bypassRules.split(/[,;\s]+/);
  for (let i = 0; i < rules.length; i++) {
    const r = rules[i].trim();
    if (!r || r === '*') continue;
    if (r.includes('/') || r.startsWith('*.')) continue;
    out.push(r.startsWith('.') ? r.slice(1) : r);
  }
  return out;
}

export function resolveEffectiveProxy(
  proxy?: ProxyConfig,
  password?: string,
  targetUrl?: string
): ResolvedProxySelection | undefined {
  if (proxy && proxy.enabled && proxy.host && proxy.host.trim().length > 0 && proxy.port > 0) {
    if (targetUrl && proxy.bypass && shouldBypassProxy(targetUrl, proxy.bypass)) {
      return undefined;
    }
    return {
      proxy: normalizeProxyConfig(proxy),
      password: password || '',
      source: 'provider'
    };
  }
  if (globalHttpProxyConfig && globalHttpProxyConfig.enabled &&
    globalHttpProxyConfig.host.trim().length > 0 && globalHttpProxyConfig.port > 0) {
    if (targetUrl && shouldBypassProxy(targetUrl, globalHttpProxyConfig.bypass)) {
      return undefined;
    }
    return {
      proxy: globalHttpProxyConfig,
      password: globalHttpProxyPassword,
      source: 'global'
    };
  }
  return undefined;
}

function buildDirectHttpProxyConfig(proxy: ProxyConfig, password?: string): http.HttpProxy {
  const cfg: http.HttpProxy = {
    host: proxy.host.trim(),
    port: proxy.port,
    exclusionList: parseProxyExclusionList(proxy.bypass)
  };
  if (proxy.username && proxy.username.trim().length > 0) {
    cfg.username = proxy.username.trim();
    cfg.password = password || '';
  }
  return cfg;
}

export function buildHttpProxy(proxy?: ProxyConfig, password?: string, targetUrl?: string): http.HttpProxy | undefined {
  const resolved = resolveEffectiveProxy(proxy, password, targetUrl);
  if (!resolved || resolved.proxy.type === 'socks5') return undefined;
  return buildDirectHttpProxyConfig(resolved.proxy, resolved.password);
}

export function applyProxyToHttpOptions(
  opts: http.HttpRequestOptions,
  targetUrl?: string,
  proxy?: ProxyConfig,
  password?: string
): void {
  const resolved = resolveEffectiveProxy(proxy, password, targetUrl);
  if (!resolved) return;
  if (resolved.proxy.type === 'socks5') {
    const sCfg: http.Socks5Proxy = {
      host: resolved.proxy.host.trim(),
      port: resolved.proxy.port,
      exclusionList: parseProxyExclusionList(resolved.proxy.bypass)
    };
    if (resolved.proxy.username && resolved.proxy.username.trim().length > 0) {
      sCfg.username = resolved.proxy.username.trim();
      sCfg.password = resolved.password || '';
    }
    opts.usingSocks5Proxy = sCfg;
    return;
  }
  opts.usingProxy = buildDirectHttpProxyConfig(resolved.proxy, resolved.password);
}

export function buildRcpProxyConfiguration(
  targetUrl?: string,
  proxy?: ProxyConfig,
  password?: string
): rcp.ProxyConfiguration {
  const resolved = resolveEffectiveProxy(proxy, password, targetUrl);
  if (!resolved) {
    if ((proxy && proxy.enabled) || (globalHttpProxyConfig && globalHttpProxyConfig.enabled)) {
      return 'no-proxy';
    }
    return 'system';
  }
  const scheme = resolved.proxy.type === 'socks5'
    ? 'socks5://'
    : (resolved.proxy.type === 'https' ? 'https://' : 'http://');
  const host = resolved.proxy.host.trim();
  const formattedHost = host.includes(':') && !host.startsWith('[') ? `[${host}]` : host;
  let auth = '';
  if (resolved.proxy.username && resolved.proxy.username.trim().length > 0) {
    auth = encodeURIComponent(resolved.proxy.username.trim()) + ':' + encodeURIComponent(resolved.password || '') + '@';
  }
  const webProxy: rcp.WebProxy = {
    url: `${scheme}${auth}${formattedHost}:${resolved.proxy.port}`
  };
  return webProxy;
}
