import { hexWithAlpha, normalizeHexColor } from './ImmersiveUtils';

export interface ContinuousTaskProgressPayload {
  title: string;
  fileName: string;
  progressValue: number;
  isMute: boolean;
}

export interface BlankScreenSummary {
  code: number;
  category: string;
  message: string;
  recoverable: boolean;
}

export interface CustomThemeTokensPayload {
  canvas: string;
  surface: string;
  panel: string;
  ink: string;
  muted: string;
  accent: string;
  onAccent: string;
  tint: string;
  line: string;
  warning: string;
}

export interface ChatMessageSyncInput {
  id: string;
  signature: string;
}

export type ChatMessageDiffOpKind = 'none' | 'reload' | 'append' | 'change' | 'delete';

export interface ChatMessageDiffPlan {
  kind: ChatMessageDiffOpKind;
  indices: number[];
}

function clipText(raw: string, maxLen: number, fallback: string): string {
  const trimmed = raw.trim();
  if (trimmed.length === 0) {
    return fallback;
  }
  if (trimmed.length <= maxLen) {
    return trimmed;
  }
  return trimmed.slice(0, Math.max(1, maxLen - 1)) + '…';
}

/**
 * 构建 API 26.0.1 长时任务进度条载荷，规范化标题、副标题与 [0, 100] 整数进度。
 */
export function buildContinuousTaskProgressPayload(
  title: string,
  detail: string,
  progressValue: number
): ContinuousTaskProgressPayload {
  const safeValue = Number.isFinite(progressValue) ? progressValue : 0;
  const clamped = Math.round(Math.max(0, Math.min(100, safeValue)));
  return {
    title: clipText(title, 48, 'Kelivo 正在后台生成回复'),
    fileName: clipText(detail, 96, '正在处理中…'),
    progressValue: clamped,
    isMute: true
  };
}

/**
 * 将 WebView 26.0.1 BlankScreenReason 枚举值归因为可读中文诊断信息。
 */
export function classifyBlankScreenReason(reasonCode: number): BlankScreenSummary {
  switch (reasonCode) {
    case 101:
      return { code: 101, category: '网络层', message: 'DNS 解析失败，请检查域名或网络设置', recoverable: true };
    case 102:
      return { code: 102, category: '网络层', message: '主文档请求超时，可尝试重新加载或切回外置浏览器', recoverable: true };
    case 103:
      return { code: 103, category: '网络层', message: '目标服务拒绝连接', recoverable: true };
    case 104:
      return { code: 104, category: '网络层', message: '网络连接被重置', recoverable: true };
    case 105:
      return { code: 105, category: '网络层', message: 'SSL 握手失败', recoverable: true };
    case 106:
      return { code: 106, category: '网络层', message: '站点 TLS 证书校验异常', recoverable: true };
    case 107:
      return { code: 107, category: '网络层', message: '当前设备网络未连接', recoverable: true };
    case 108:
      return { code: 108, category: '网络层', message: '页面发生重定向循环', recoverable: true };
    case 109:
      return { code: 109, category: '网络层', message: '代理连接异常', recoverable: true };
    case 199:
      return { code: 199, category: '网络层', message: '其他网络异常导致页面空白', recoverable: true };
    case 201:
      return { code: 201, category: '资源层', message: '主文档响应内容为空', recoverable: true };
    case 202:
      return { code: 202, category: '资源层', message: '服务端返回 HTTP 4xx 错误', recoverable: true };
    case 203:
      return { code: 203, category: '资源层', message: '服务端返回 HTTP 5xx 错误', recoverable: true };
    case 210:
      return { code: 210, category: '资源层', message: '全局 JS 资源加载失败', recoverable: true };
    case 211:
      return { code: 211, category: '资源层', message: '样式表 CSS 资源加载失败', recoverable: true };
    case 212:
      return { code: 212, category: '资源层', message: '多项关键子资源加载失败', recoverable: true };
    case 213:
      return { code: 213, category: '资源层', message: '资源加载被跨域策略（CORS）拦截', recoverable: true };
    case 214:
      return { code: 214, category: '资源层', message: '内容安全策略（CSP）阻止页面脚本执行', recoverable: true };
    case 215:
      return { code: 215, category: '资源层', message: 'HTTPS 页面中的混合内容被拦截', recoverable: true };
    case 301:
      return { code: 301, category: '渲染与脚本', message: '页面 JavaScript 运行时发生未捕获异常', recoverable: true };
    case 312:
      return { code: 312, category: '渲染与脚本', message: '未检测到有效首次内容绘制（FCP 超时）', recoverable: true };
    case 401:
      return { code: 401, category: '进程与内核', message: 'WebView 渲染进程发生崩溃', recoverable: true };
    case 402:
      return { code: 402, category: '进程与内核', message: 'WebView 渲染进程被系统回收', recoverable: true };
    case 403:
      return { code: 403, category: '进程与内核', message: 'WebView GPU 进程发生崩溃', recoverable: true };
    case 404:
      return { code: 404, category: '进程与内核', message: 'WebView GPU 看门狗超时', recoverable: true };
    case 501:
      return { code: 501, category: '容器布局', message: 'WebView 容器尺寸为零导致不可见', recoverable: true };
    default:
      return { code: reasonCode, category: '未知原因', message: '检测到白屏事件（错误码 ' + String(reasonCode) + '）', recoverable: true };
  }
}

export function describeBlankScreenReason(reasonCode: number): string {
  const s = classifyBlankScreenReason(reasonCode);
  return '[' + s.category + ' ' + String(s.code) + '] ' + s.message;
}

function parseRgbChannels(hex6: string): number[] {
  const clean = hex6.startsWith('#') ? hex6.slice(1) : hex6;
  const rgbPart = clean.length >= 6 ? clean.slice(clean.length - 6) : '6B4EFF';
  const r = parseInt(rgbPart.slice(0, 2), 16);
  const g = parseInt(rgbPart.slice(2, 4), 16);
  const b = parseInt(rgbPart.slice(4, 6), 16);
  return [
    Number.isFinite(r) ? r : 107,
    Number.isFinite(g) ? g : 78,
    Number.isFinite(b) ? b : 255
  ];
}

function toHexByte(val: number): string {
  const clamped = Math.max(0, Math.min(255, Math.round(val)));
  const hex = clamped.toString(16).toUpperCase();
  return hex.length < 2 ? '0' + hex : hex;
}

function blendRgbHex(baseHex6: string, targetHex6: string, baseWeight: number): string {
  const c1 = parseRgbChannels(baseHex6);
  const c2 = parseRgbChannels(targetHex6);
  const w1 = Math.max(0, Math.min(1, baseWeight));
  const w2 = 1 - w1;
  const r = toHexByte(c1[0] * w1 + c2[0] * w2);
  const g = toHexByte(c1[1] * w1 + c2[1] * w2);
  const b = toHexByte(c1[2] * w1 + c2[2] * w2);
  return '#' + r + g + b;
}

function computeRelativeLuminance(hex6: string): number {
  const c = parseRgbChannels(hex6);
  const mapChannel = (v: number): number => {
    const srgb = v / 255;
    return srgb <= 0.03928 ? srgb / 12.92 : Math.pow((srgb + 0.055) / 1.055, 2.4);
  };
  return 0.2126 * mapChannel(c[0]) + 0.7152 * mapChannel(c[1]) + 0.0722 * mapChannel(c[2]);
}

/**
 * 基于 HdsColorPicker 选定的主色调推导与当前明暗模式匹配的自定义主题色板，确保文字对比度可用。
 */
export function buildCustomThemeTokensFromAccent(accentHex: string, isDark: boolean): CustomThemeTokensPayload {
  const normalized = normalizeHexColor(accentHex, '#6B4EFF');
  const pureRgb = normalized.length === 9 ? '#' + normalized.slice(3) : normalized;
  const lum = computeRelativeLuminance(pureRgb);
  const onAccent = lum > 0.42 ? '#111318' : '#FFFFFF';

  if (isDark) {
    return {
      canvas: '#121318',
      surface: '#1A1C24',
      panel: blendRgbHex(pureRgb, '#1E202A', 0.14),
      ink: '#ECEDF3',
      muted: '#A6AAB8',
      accent: pureRgb,
      onAccent,
      tint: blendRgbHex(pureRgb, '#1F2230', 0.28),
      line: hexWithAlpha(pureRgb, '2E'),
      warning: '#FF8A80'
    };
  }
  return {
    canvas: blendRgbHex(pureRgb, '#F9FAFC', 0.04),
    surface: '#FFFFFF',
    panel: blendRgbHex(pureRgb, '#F3F5FA', 0.08),
    ink: '#171923',
    muted: '#5D6475',
    accent: pureRgb,
    onAccent,
    tint: blendRgbHex(pureRgb, '#FFFFFF', 0.16),
    line: '#1A000000',
    warning: '#BA1A1A'
  };
}

export function serializeCustomThemeFromAccent(accentHex: string, isDark: boolean): string {
  return JSON.stringify(buildCustomThemeTokensFromAccent(accentHex, isDark), null, 2);
}

/**
 * 计算消息列表前后快照的最小增量变更计划，配合 LazyForEach DataChangeListener 减少整列表重建。
 */
export function planChatMessageSync(prev: ChatMessageSyncInput[], next: ChatMessageSyncInput[]): ChatMessageDiffPlan {
  const prevLen = prev.length;
  const nextLen = next.length;

  if (prevLen === 0 && nextLen === 0) {
    return { kind: 'none', indices: [] };
  }

  if (prevLen === nextLen) {
    const changed: number[] = [];
    for (let i = 0; i < prevLen; i++) {
      if (prev[i].id !== next[i].id) {
        return { kind: 'reload', indices: [] };
      }
      if (prev[i].signature !== next[i].signature) {
        changed.push(i);
      }
    }
    if (changed.length === 0) {
      return { kind: 'none', indices: [] };
    }
    if (changed.length <= 3) {
      return { kind: 'change', indices: changed };
    }
    return { kind: 'reload', indices: [] };
  }

  if (nextLen > prevLen) {
    for (let i = 0; i < prevLen; i++) {
      if (prev[i].id !== next[i].id || prev[i].signature !== next[i].signature) {
        return { kind: 'reload', indices: [] };
      }
    }
    const appended: number[] = [];
    for (let i = prevLen; i < nextLen; i++) {
      appended.push(i);
    }
    return { kind: 'append', indices: appended };
  }

  if (nextLen === prevLen - 1 && prevLen > 0) {
    let deleteIndex = -1;
    let pi = 0;
    let ni = 0;
    while (pi < prevLen && ni < nextLen) {
      if (prev[pi].id === next[ni].id && prev[pi].signature === next[ni].signature) {
        pi++;
        ni++;
      } else if (deleteIndex < 0) {
        deleteIndex = pi;
        pi++;
      } else {
        return { kind: 'reload', indices: [] };
      }
    }
    if (deleteIndex < 0) {
      deleteIndex = prevLen - 1;
    }
    return { kind: 'delete', indices: [deleteIndex] };
  }

  return { kind: 'reload', indices: [] };
}
