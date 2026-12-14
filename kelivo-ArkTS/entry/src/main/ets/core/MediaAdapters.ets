import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { http } from '@kit.NetworkKit';
import { HeaderEntry, Provider, resolveEffectiveApiKey } from './Models';
import { applyProxyToHttpOptions, completeOnce } from './ChatClient';
import { buildProviderHeaders, resolveEndpointUrl } from './Protocol';
import {
  MediaAdapterFamily,
  MediaGenerationParams,
  MediaMode,
  MediaOutputItem,
  MediaReferenceImage,
  detectMediaAdapterFamily
} from './MediaCreationModels';

export interface MediaGenerationRequest {
  provider: Provider;
  apiKey: string;
  proxyPassword?: string;
  modelId: string;
  mode: MediaMode;
  prompt: string;
  params: MediaGenerationParams;
  filesDir: string;
  referenceImage?: MediaReferenceImage;
  endFrameImage?: MediaReferenceImage;
  onProgress?: (statusText: string, remoteTaskId?: string) => void;
  isCancelled?: () => boolean;
}

export interface MediaGenerationResult {
  adapter: MediaAdapterFamily;
  outputs: MediaOutputItem[];
  remoteTaskId?: string;
  textSummary?: string;
}

interface ParsedDataUri {
  mime: string;
  b64: string;
}

interface DashScopeImageParams {
  size: string;
  n: number;
  seed?: number;
}

interface DashScopeImageInput {
  prompt: string;
  negative_prompt?: string;
}

interface DashScopeVideoParams {
  size: string;
  duration: number;
  prompt_extend: boolean;
}

interface DashScopeVideoInput {
  prompt: string;
  img_url?: string;
}

function asRecord(v: Object | undefined | null): Record<string, Object> | undefined {
  if (v && typeof v === 'object' && !Array.isArray(v)) {
    return v as Record<string, Object>;
  }
  return undefined;
}

function asArray(v: Object | undefined | null): Object[] {
  return Array.isArray(v) ? (v as Object[]) : [];
}

function asString(v: Object | undefined | null): string {
  return typeof v === 'string' ? v : '';
}

function sleepMs(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void) => {
    setTimeout(() => resolve(), ms);
  });
}

function trimSlash(url: string): string {
  return url.trim().replace(/\/+$/, '');
}

function parseDataUri(uri: string): ParsedDataUri | undefined {
  const clean = uri.trim();
  if (!clean.startsWith('data:')) return undefined;
  const comma = clean.indexOf(',');
  if (comma < 0) return undefined;
  const meta = clean.slice(5, comma);
  const mime = meta.split(';')[0] || 'image/png';
  const b64 = clean.slice(comma + 1).trim();
  if (!b64) return undefined;
  return { mime, b64 };
}

function extForMime(mime: string, fallbackKind: MediaMode): string {
  const lower = mime.toLowerCase();
  if (lower.includes('jpeg') || lower.includes('jpg')) return 'jpg';
  if (lower.includes('webp')) return 'webp';
  if (lower.includes('gif')) return 'gif';
  if (lower.includes('mp4') || lower.includes('video/')) return 'mp4';
  return fallbackKind === 'video' ? 'mp4' : 'png';
}

async function ensureMediaDir(filesDir: string): Promise<string> {
  const base = trimSlash(filesDir) + '/media';
  try {
    const ok = await fs.access(base);
    if (!ok) await fs.mkdir(base, true);
  } catch (_) {
    try { await fs.mkdir(base, true); } catch (__) {}
  }
  return base;
}

async function writeMediaBytes(
  filesDir: string,
  bytes: Uint8Array,
  mime: string,
  kind: MediaMode
): Promise<string> {
  const dir = await ensureMediaDir(filesDir);
  const ext = extForMime(mime, kind);
  const id = util.generateRandomUUID(true).replace(/-/g, '').slice(0, 16);
  const path = `${dir}/media_${Date.now()}_${id}.${ext}`;
  const file = await fs.open(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
  try {
    let offset = 0;
    while (offset < bytes.length) {
      const slice = bytes.buffer.slice(bytes.byteOffset + offset, bytes.byteOffset + bytes.length);
      const written = await fs.write(file.fd, slice);
      if (written <= 0) break;
      offset += written;
    }
    await fs.fsync(file.fd);
  } finally {
    await fs.close(file.fd);
  }
  return path;
}

async function saveBase64Media(
  filesDir: string,
  b64: string,
  mime: string,
  kind: MediaMode,
  width?: number,
  height?: number,
  durationSeconds?: number
): Promise<MediaOutputItem> {
  const bytes = new util.Base64Helper().decodeSync(b64.replace(/\s+/g, ''));
  const filePath = await writeMediaBytes(filesDir, bytes, mime, kind);
  return {
    id: util.generateRandomUUID(true),
    kind,
    mime,
    filePath,
    width,
    height,
    durationSeconds
  };
}

export async function readImageFileAsReference(
  filePath: string,
  mime: string = 'image/png',
  name: string = 'reference.png'
): Promise<MediaReferenceImage | undefined> {
  if (!filePath.trim()) return undefined;
  const st = await fs.stat(filePath);
  if (st.size <= 0 || st.size > 20 * 1024 * 1024) return undefined;
  const file = await fs.open(filePath, fs.OpenMode.READ_ONLY);
  try {
    const buf = new ArrayBuffer(st.size);
    const readLen = await fs.read(file.fd, buf);
    const bytes = new Uint8Array(buf, 0, Math.max(0, readLen));
    const b64 = new util.Base64Helper().encodeToStringSync(bytes);
    return { name, mime, filePath, dataBase64: b64 };
  } finally {
    await fs.close(file.fd);
  }
}

export function referenceToDataUri(ref?: MediaReferenceImage): string {
  if (!ref || !ref.dataBase64) return '';
  if (ref.dataBase64.startsWith('data:')) return ref.dataBase64;
  return `data:${ref.mime || 'image/png'};base64,${ref.dataBase64}`;
}

function cloneHeaderMap(headers: Record<string, string>): Record<string, string> {
  const out: Record<string, string> = {};
  const keys = Object.keys(headers);
  for (let i = 0; i < keys.length; i++) {
    out[keys[i]] = headers[keys[i]];
  }
  return out;
}

function buildErrorMessage(status: number, body: string): string {
  try {
    const obj = JSON.parse(body) as Record<string, Object>;
    const errObj = asRecord(obj['error']);
    const msg = asString(errObj?.['message']) || asString(obj['message']) || asString(obj['msg']);
    if (msg) return `HTTP ${status} · ${msg}`;
  } catch (_) {}
  const trimmed = body.trim();
  return trimmed ? `HTTP ${status} · ${trimmed.slice(0, 220)}` : `HTTP ${status}`;
}

async function httpJsonRequest(
  method: http.RequestMethod,
  url: string,
  headers: Record<string, string>,
  provider: Provider,
  proxyPassword?: string,
  body?: string,
  timeoutMs: number = 120000
): Promise<Record<string, Object>> {
  const client = http.createHttp();
  try {
    const opts: http.HttpRequestOptions = {
      method,
      header: headers,
      extraData: body,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 25000,
      readTimeout: timeoutMs,
      usingCache: false
    };
    applyProxyToHttpOptions(opts, url, provider.proxy, proxyPassword);
    const resp = await client.request(url, opts);
    const raw = typeof resp.result === 'string' ? resp.result : '';
    if (resp.responseCode < 200 || resp.responseCode >= 300) {
      throw new Error(buildErrorMessage(resp.responseCode, raw));
    }
    if (!raw.trim()) {
      const empty: Record<string, Object> = {};
      return empty;
    }
    const parsed = JSON.parse(raw) as Record<string, Object>;
    return parsed || {};
  } finally {
    client.destroy();
  }
}

async function downloadMediaToFile(
  url: string,
  filesDir: string,
  kind: MediaMode,
  provider: Provider,
  proxyPassword?: string,
  extraHeaders?: Record<string, string>,
  width?: number,
  height?: number,
  durationSeconds?: number
): Promise<MediaOutputItem> {
  const dataUri = parseDataUri(url);
  if (dataUri) {
    return saveBase64Media(filesDir, dataUri.b64, dataUri.mime, kind, width, height, durationSeconds);
  }
  const client = http.createHttp();
  try {
    const headers: Record<string, string> = extraHeaders ? cloneHeaderMap(extraHeaders) : {};
    const opts: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      header: headers,
      expectDataType: http.HttpDataType.ARRAY_BUFFER,
      connectTimeout: 25000,
      readTimeout: 180000,
      usingCache: false
    };
    applyProxyToHttpOptions(opts, url, provider.proxy, proxyPassword);
    const resp = await client.request(url, opts);
    if (resp.responseCode < 200 || resp.responseCode >= 300) {
      throw new Error(`下载媒体失败 (HTTP ${resp.responseCode})`);
    }
    const buf = resp.result as ArrayBuffer;
    const bytes = new Uint8Array(buf);
    const headerRec = asRecord(resp.header as Object);
    let contentType = asString(headerRec?.['content-type']) || asString(headerRec?.['Content-Type']);
    if (contentType.includes(';')) {
      contentType = contentType.split(';')[0].trim();
    }
    if (!contentType) {
      contentType = kind === 'video' ? 'video/mp4' : 'image/png';
    }
    const filePath = await writeMediaBytes(filesDir, bytes, contentType, kind);
    return {
      id: util.generateRandomUUID(true),
      kind,
      mime: contentType,
      filePath,
      remoteUrl: url,
      width,
      height,
      durationSeconds
    };
  } finally {
    client.destroy();
  }
}

function mergeCustomHeaders(base: Record<string, string>, entries?: HeaderEntry[]): Record<string, string> {
  if (!entries || entries.length === 0) return base;
  for (let i = 0; i < entries.length; i++) {
    const k = entries[i].key.trim();
    if (k) base[k] = entries[i].value;
  }
  return base;
}

function dashScopeRootBase(baseUrl: string): string {
  const clean = trimSlash(baseUrl);
  if (clean.includes('/compatible-mode')) {
    return clean.replace(/\/compatible-mode(?:\/v\d+)?$/i, '') + '/api/v1';
  }
  if (clean.endsWith('/api/v1')) return clean;
  if (clean.endsWith('/v1')) return clean.slice(0, clean.length - 3) + '/api/v1';
  return clean + '/api/v1';
}

function geminiBaseAndOrigin(baseUrl: string): string {
  return trimSlash(baseUrl);
}

function geminiOriginOnly(baseUrl: string): string {
  const clean = trimSlash(baseUrl);
  const idx = clean.indexOf('://');
  if (idx < 0) return clean;
  const slash = clean.indexOf('/', idx + 3);
  return slash >= 0 ? clean.slice(0, slash) : clean;
}

async function runOpenAiLikeImage(
  req: MediaGenerationRequest,
  adapter: MediaAdapterFamily,
  effectiveKey: string
): Promise<MediaGenerationResult> {
  const base = trimSlash(req.provider.baseUrl);
  const url = resolveEndpointUrl(base, undefined, '/images/generations');
  const headers = buildProviderHeaders(req.provider, effectiveKey);
  const bodyObj: Record<string, Object> = {};
  bodyObj['model'] = req.modelId;
  bodyObj['prompt'] = req.prompt;
  const count = Math.max(1, Math.min(4, req.params.imageCount || 1));

  if (adapter === 'siliconflow') {
    bodyObj['image_size'] = `${req.params.width}x${req.params.height}`;
    bodyObj['batch_size'] = count;
    if (req.params.negativePrompt.trim()) {
      bodyObj['negative_prompt'] = req.params.negativePrompt.trim();
    }
    if (req.params.seed !== undefined && req.params.seed > 0) {
      bodyObj['seed'] = req.params.seed;
    }
    const refUri = referenceToDataUri(req.referenceImage);
    if (refUri) bodyObj['image'] = refUri;
  } else if (adapter === 'grok') {
    bodyObj['n'] = count;
    bodyObj['response_format'] = 'b64_json';
  } else if (adapter === 'ark') {
    bodyObj['size'] = `${req.params.width}x${req.params.height}`;
    bodyObj['response_format'] = 'b64_json';
    const refUri = referenceToDataUri(req.referenceImage);
    if (refUri) bodyObj['image'] = refUri;
  } else if (adapter === 'zhipu') {
    bodyObj['size'] = `${req.params.width}x${req.params.height}`;
    if (req.params.quality === 'hd') bodyObj['quality'] = 'hd';
  } else {
    bodyObj['n'] = count;
    bodyObj['size'] = `${req.params.width}x${req.params.height}`;
    if (req.params.quality && req.params.quality !== 'standard') {
      bodyObj['quality'] = req.params.quality;
    }
    if (!req.modelId.toLowerCase().includes('gpt-image')) {
      bodyObj['response_format'] = 'b64_json';
    }
  }

  req.onProgress?.('正在生成图像…');
  const json = await httpJsonRequest(
    http.RequestMethod.POST, url, headers, req.provider, req.proxyPassword, JSON.stringify(bodyObj)
  );
  const items = asArray(json['data']).length > 0 ? asArray(json['data']) : asArray(json['images']);
  const outputs: MediaOutputItem[] = [];
  for (let i = 0; i < items.length; i++) {
    const item = asRecord(items[i]);
    if (!item) continue;
    const b64 = asString(item['b64_json']) || asString(item['base64']);
    const remote = asString(item['url']);
    if (b64) {
      outputs.push(await saveBase64Media(req.filesDir, b64, 'image/png', 'image', req.params.width, req.params.height));
    } else if (remote) {
      outputs.push(await downloadMediaToFile(
        remote, req.filesDir, 'image', req.provider, req.proxyPassword, undefined, req.params.width, req.params.height
      ));
    }
  }
  if (outputs.length === 0) throw new Error('模型未返回有效图像结果');
  return { adapter, outputs };
}

async function runGeminiImagen(
  req: MediaGenerationRequest,
  effectiveKey: string
): Promise<MediaGenerationResult> {
  const base = geminiBaseAndOrigin(req.provider.baseUrl);
  const url = `${base}/models/${encodeURIComponent(req.modelId)}:predict`;
  const headers = buildProviderHeaders(req.provider, effectiveKey);
  const inst: Record<string, Object> = {};
  inst['prompt'] = req.prompt;
  const paramObj: Record<string, Object> = {};
  paramObj['sampleCount'] = Math.max(1, Math.min(4, req.params.imageCount || 1));
  paramObj['aspectRatio'] = req.params.aspectRatio || '1:1';
  const bodyObj: Record<string, Object> = {};
  bodyObj['instances'] = [inst];
  bodyObj['parameters'] = paramObj;

  req.onProgress?.('正在调用 Imagen 生成…');
  const json = await httpJsonRequest(
    http.RequestMethod.POST, url, headers, req.provider, req.proxyPassword, JSON.stringify(bodyObj)
  );
  const preds = asArray(json['predictions']);
  const outputs: MediaOutputItem[] = [];
  for (let i = 0; i < preds.length; i++) {
    const p = asRecord(preds[i]);
    const b64 = asString(p?.['bytesBase64Encoded']);
    const mime = asString(p?.['mimeType']) || 'image/png';
    if (b64) {
      outputs.push(await saveBase64Media(req.filesDir, b64, mime, 'image', req.params.width, req.params.height));
    }
  }
  if (outputs.length === 0) throw new Error('Imagen 未返回图片数据');
  return { adapter: 'gemini_imagen', outputs };
}

async function runGeminiNativeImage(
  req: MediaGenerationRequest,
  effectiveKey: string
): Promise<MediaGenerationResult> {
  const base = geminiBaseAndOrigin(req.provider.baseUrl);
  const url = `${base}/models/${encodeURIComponent(req.modelId)}:generateContent`;
  const headers = buildProviderHeaders(req.provider, effectiveKey);
  const parts: Record<string, Object>[] = [];
  const textPart: Record<string, Object> = {};
  textPart['text'] = req.prompt;
  parts.push(textPart);
  if (req.referenceImage && req.referenceImage.dataBase64) {
    const inlineObj: Record<string, Object> = {};
    inlineObj['mimeType'] = req.referenceImage.mime || 'image/png';
    inlineObj['data'] = req.referenceImage.dataBase64;
    const refPart: Record<string, Object> = {};
    refPart['inlineData'] = inlineObj;
    parts.push(refPart);
  }
  const msgObj: Record<string, Object> = {};
  msgObj['role'] = 'user';
  msgObj['parts'] = parts;
  const imgCfg: Record<string, Object> = {};
  imgCfg['aspectRatio'] = req.params.aspectRatio || '1:1';
  const genCfg: Record<string, Object> = {};
  genCfg['responseModalities'] = ['TEXT', 'IMAGE'];
  genCfg['imageConfig'] = imgCfg;
  const bodyObj: Record<string, Object> = {};
  bodyObj['contents'] = [msgObj];
  bodyObj['generationConfig'] = genCfg;

  req.onProgress?.('正在生成 Gemini 图像…');
  const json = await httpJsonRequest(
    http.RequestMethod.POST, url, headers, req.provider, req.proxyPassword, JSON.stringify(bodyObj)
  );
  const cands = asArray(json['candidates']);
  const outputs: MediaOutputItem[] = [];
  let textSummary = '';
  for (let i = 0; i < cands.length; i++) {
    const content = asRecord(asRecord(cands[i])?.['content']);
    const cParts = asArray(content?.['parts']);
    for (let j = 0; j < cParts.length; j++) {
      const part = asRecord(cParts[j]);
      if (!part) continue;
      const t = asString(part['text']);
      if (t) textSummary += (textSummary ? '\n' : '') + t;
      const inline = asRecord(part['inlineData']) || asRecord(part['inline_data']);
      const b64 = asString(inline?.['data']);
      const mime = asString(inline?.['mimeType']) || asString(inline?.['mime_type']) || 'image/png';
      if (b64) {
        outputs.push(await saveBase64Media(req.filesDir, b64, mime, 'image', req.params.width, req.params.height));
      }
    }
  }
  if (outputs.length === 0) throw new Error(textSummary || 'Gemini 未返回生成图像');
  return { adapter: 'gemini_native_image', outputs, textSummary };
}

async function runChatCompletionsImage(
  req: MediaGenerationRequest,
  effectiveKey: string
): Promise<MediaGenerationResult> {
  const base = trimSlash(req.provider.baseUrl);
  const url = resolveEndpointUrl(base, req.provider.chatPath, '/chat/completions');
  const headers = buildProviderHeaders(req.provider, effectiveKey);
  const contentItems: Object[] = [];
  const textPart: Record<string, Object> = {};
  textPart['type'] = 'text';
  textPart['text'] = req.prompt;
  contentItems.push(textPart);
  const refUri = referenceToDataUri(req.referenceImage);
  if (refUri) {
    const imgUrlObj: Record<string, Object> = {};
    imgUrlObj['url'] = refUri;
    const imgPart: Record<string, Object> = {};
    imgPart['type'] = 'image_url';
    imgPart['image_url'] = imgUrlObj;
    contentItems.push(imgPart);
  }
  const msgObj: Record<string, Object> = {};
  msgObj['role'] = 'user';
  msgObj['content'] = contentItems.length === 1 ? req.prompt : contentItems;
  const bodyObj: Record<string, Object> = {};
  bodyObj['model'] = req.modelId;
  bodyObj['messages'] = [msgObj];
  bodyObj['stream'] = false;

  req.onProgress?.('正在生成图像…');
  const json = await httpJsonRequest(
    http.RequestMethod.POST, url, headers, req.provider, req.proxyPassword, JSON.stringify(bodyObj)
  );
  const choices = asArray(json['choices']);
  const firstMsg = asRecord(asRecord(choices[0])?.['message']);
  const outputs: MediaOutputItem[] = [];
  const imgs = asArray(firstMsg?.['images']);
  for (let i = 0; i < imgs.length; i++) {
    const rec = asRecord(imgs[i]);
    const urlObj = asRecord(rec?.['image_url']);
    const u = asString(urlObj?.['url']) || asString(rec?.['url']);
    if (u) {
      outputs.push(await downloadMediaToFile(u, req.filesDir, 'image', req.provider, req.proxyPassword));
    }
  }
  const rawContent = asString(firstMsg?.['content']);
  if (rawContent) {
    const dataMatches = rawContent.match(/data:image\/[a-zA-Z0-9.+-]+;base64,[A-Za-z0-9+/=]+/g) || [];
    for (let i = 0; i < dataMatches.length; i++) {
      outputs.push(await downloadMediaToFile(dataMatches[i], req.filesDir, 'image', req.provider, req.proxyPassword));
    }
    const urlMatches = rawContent.match(/https?:\/\/[^\s)"'>]+?\.(?:png|jpg|jpeg|webp)(?:\?[^\s)"'>]*)?/gi) || [];
    for (let i = 0; i < urlMatches.length; i++) {
      outputs.push(await downloadMediaToFile(urlMatches[i], req.filesDir, 'image', req.provider, req.proxyPassword));
    }
    if (outputs.length === 0) {
      const mdLinks = rawContent.match(/!\[[^\]]*\]\((https?:\/\/[^\s)]+)\)/gi) || [];
      for (let i = 0; i < mdLinks.length; i++) {
        const inner = mdLinks[i].replace(/^!\[[^\]]*\]\(/, '').replace(/\)$/, '');
        outputs.push(await downloadMediaToFile(inner, req.filesDir, 'image', req.provider, req.proxyPassword));
      }
    }
  }
  if (outputs.length === 0) throw new Error('对话生图模型未返回图片内容');
  return { adapter: 'chat_completions', outputs };
}

async function runDashScopeMedia(
  req: MediaGenerationRequest,
  effectiveKey: string
): Promise<MediaGenerationResult> {
  const apiBase = dashScopeRootBase(req.provider.baseUrl);
  const headers = buildProviderHeaders(req.provider, effectiveKey);
  headers['X-DashScope-Async'] = 'enable';

  let submitUrl = `${apiBase}/services/aigc/text2image/image-synthesis`;
  const bodyObj: Record<string, Object> = {};
  bodyObj['model'] = req.modelId;
  if (req.mode === 'video') {
    submitUrl = `${apiBase}/services/aigc/video-generation/video-synthesis`;
    const inputObj: DashScopeVideoInput = { prompt: req.prompt };
    const refUri = referenceToDataUri(req.referenceImage);
    if (refUri) inputObj.img_url = refUri;
    const pObj: DashScopeVideoParams = {
      size: `${req.params.width}*${req.params.height}`,
      duration: Math.max(2, Math.min(10, req.params.durationSeconds || 5)),
      prompt_extend: req.params.promptOptimize !== false
    };
    bodyObj['input'] = inputObj as Object;
    bodyObj['parameters'] = pObj as Object;
  } else {
    const inputObj: DashScopeImageInput = { prompt: req.prompt };
    if (req.params.negativePrompt.trim()) {
      inputObj.negative_prompt = req.params.negativePrompt.trim();
    }
    const pObj: DashScopeImageParams = {
      size: `${req.params.width}*${req.params.height}`,
      n: Math.max(1, Math.min(4, req.params.imageCount || 1))
    };
    if (req.params.seed !== undefined && req.params.seed > 0) pObj.seed = req.params.seed;
    bodyObj['input'] = inputObj as Object;
    bodyObj['parameters'] = pObj as Object;
  }

  req.onProgress?.('正在提交百炼异步任务…');
  const submitResp = await httpJsonRequest(
    http.RequestMethod.POST, submitUrl, headers, req.provider, req.proxyPassword, JSON.stringify(bodyObj)
  );
  const outRec = asRecord(submitResp['output']);
  const taskId = asString(outRec?.['task_id']);
  if (!taskId) throw new Error('百炼未返回 task_id');
  req.onProgress?.(`百炼任务运行中 (${taskId.slice(0, 8)})…`, taskId);

  const pollUrl = `${apiBase}/tasks/${encodeURIComponent(taskId)}`;
  const pollHeaders = buildProviderHeaders(req.provider, effectiveKey);
  for (let attempt = 0; attempt < 150; attempt++) {
    if (req.isCancelled?.()) throw new Error('已取消生成任务');
    await sleepMs(2500);
    if (req.isCancelled?.()) throw new Error('已取消生成任务');
    const pollResp = await httpJsonRequest(
      http.RequestMethod.GET, pollUrl, pollHeaders, req.provider, req.proxyPassword
    );
    const pollOut = asRecord(pollResp['output']);
    const status = asString(pollOut?.['task_status']).toUpperCase();
    if (status === 'FAILED' || status === 'CANCELED') {
      throw new Error(asString(pollOut?.['message']) || '百炼生成任务失败');
    }
    if (status === 'SUCCEEDED') {
      const outputs: MediaOutputItem[] = [];
      const videoUrl = asString(pollOut?.['video_url']);
      if (videoUrl) {
        outputs.push(await downloadMediaToFile(
          videoUrl, req.filesDir, 'video', req.provider, req.proxyPassword, undefined,
          req.params.width, req.params.height, req.params.durationSeconds
        ));
      }
      const results = asArray(pollOut?.['results']);
      for (let i = 0; i < results.length; i++) {
        const resRec = asRecord(results[i]);
        const u = asString(resRec?.['url']);
        if (u) {
          outputs.push(await downloadMediaToFile(
            u, req.filesDir, req.mode, req.provider, req.proxyPassword, undefined,
            req.params.width, req.params.height, req.mode === 'video' ? req.params.durationSeconds : undefined
          ));
        }
      }
      if (outputs.length === 0) throw new Error('百炼任务完成但未返回媒体地址');
      return { adapter: 'dashscope', outputs, remoteTaskId: taskId };
    }
  }
  throw new Error('百炼任务轮询超时');
}

async function runArkVideo(
  req: MediaGenerationRequest,
  effectiveKey: string
): Promise<MediaGenerationResult> {
  const base = trimSlash(req.provider.baseUrl);
  const submitUrl = `${base}/contents/generations/tasks`;
  const headers = buildProviderHeaders(req.provider, effectiveKey);
  const contentItems: Object[] = [];
  const txtObj: Record<string, Object> = {};
  txtObj['type'] = 'text';
  txtObj['text'] = `${req.prompt} --ratio ${req.params.aspectRatio || '16:9'} --duration ${req.params.durationSeconds || 5}`;
  contentItems.push(txtObj);
  const refUri = referenceToDataUri(req.referenceImage);
  if (refUri) {
    const imgUrl: Record<string, Object> = {};
    imgUrl['url'] = refUri;
    const imgObj: Record<string, Object> = {};
    imgObj['type'] = 'image_url';
    imgObj['image_url'] = imgUrl;
    if (req.endFrameImage) imgObj['role'] = 'first_frame';
    contentItems.push(imgObj);
  }
  const endUri = referenceToDataUri(req.endFrameImage);
  if (endUri) {
    const imgUrl: Record<string, Object> = {};
    imgUrl['url'] = endUri;
    const endObj: Record<string, Object> = {};
    endObj['type'] = 'image_url';
    endObj['image_url'] = imgUrl;
    endObj['role'] = 'last_frame';
    contentItems.push(endObj);
  }
  const bodyObj: Record<string, Object> = {};
  bodyObj['model'] = req.modelId;
  bodyObj['content'] = contentItems;

  req.onProgress?.('正在提交火山方舟视频任务…');
  const submitJson = await httpJsonRequest(
    http.RequestMethod.POST, submitUrl, headers, req.provider, req.proxyPassword, JSON.stringify(bodyObj)
  );
  const taskId = asString(submitJson['id']);
  if (!taskId) throw new Error('火山方舟未返回任务 ID');
  req.onProgress?.(`方舟视频生成中 (${taskId.slice(0, 8)})…`, taskId);

  const pollUrl = `${base}/contents/generations/tasks/${encodeURIComponent(taskId)}`;
  for (let attempt = 0; attempt < 150; attempt++) {
    if (req.isCancelled?.()) throw new Error('已取消生成任务');
    await sleepMs(2500);
    if (req.isCancelled?.()) throw new Error('已取消生成任务');
    const poll = await httpJsonRequest(http.RequestMethod.GET, pollUrl, headers, req.provider, req.proxyPassword);
    const status = asString(poll['status']).toLowerCase();
    if (status === 'failed' || status === 'cancelled') {
      const errObj = asRecord(poll['error']);
      throw new Error(asString(errObj?.['message']) || '方舟视频生成失败');
    }
    if (status === 'succeeded') {
      const contentRec = asRecord(poll['content']);
      const vUrl = asString(contentRec?.['video_url']);
      if (!vUrl) throw new Error('方舟任务完成但缺少 video_url');
      const item = await downloadMediaToFile(
        vUrl, req.filesDir, 'video', req.provider, req.proxyPassword, undefined,
        req.params.width, req.params.height, req.params.durationSeconds
      );
      return { adapter: 'ark', outputs: [item], remoteTaskId: taskId };
    }
  }
  throw new Error('方舟视频生成轮询超时');
}

async function runZhipuVideo(
  req: MediaGenerationRequest,
  effectiveKey: string
): Promise<MediaGenerationResult> {
  const base = trimSlash(req.provider.baseUrl);
  const submitUrl = `${base}/videos/generations`;
  const headers = buildProviderHeaders(req.provider, effectiveKey);
  const bodyObj: Record<string, Object> = {};
  bodyObj['model'] = req.modelId;
  bodyObj['prompt'] = req.prompt;
  bodyObj['size'] = `${req.params.width}x${req.params.height}`;
  const refUri = referenceToDataUri(req.referenceImage);
  if (refUri) bodyObj['image_url'] = refUri;

  req.onProgress?.('正在提交智谱视频任务…');
  const submitJson = await httpJsonRequest(
    http.RequestMethod.POST, submitUrl, headers, req.provider, req.proxyPassword, JSON.stringify(bodyObj)
  );
  const taskId = asString(submitJson['id']);
  if (!taskId) throw new Error('智谱未返回视频任务 ID');
  req.onProgress?.(`智谱视频生成中 (${taskId.slice(0, 8)})…`, taskId);

  const pollUrl = `${base}/async-result/${encodeURIComponent(taskId)}`;
  for (let attempt = 0; attempt < 150; attempt++) {
    if (req.isCancelled?.()) throw new Error('已取消生成任务');
    await sleepMs(2500);
    if (req.isCancelled?.()) throw new Error('已取消生成任务');
    const poll = await httpJsonRequest(http.RequestMethod.GET, pollUrl, headers, req.provider, req.proxyPassword);
    const status = asString(poll['task_status']).toUpperCase();
    if (status === 'FAIL') {
      throw new Error('智谱视频生成失败');
    }
    if (status === 'SUCCESS') {
      const results = asArray(poll['video_result']);
      const outputs: MediaOutputItem[] = [];
      for (let i = 0; i < results.length; i++) {
        const u = asString(asRecord(results[i])?.['url']);
        if (u) {
          outputs.push(await downloadMediaToFile(
            u, req.filesDir, 'video', req.provider, req.proxyPassword, undefined,
            req.params.width, req.params.height, req.params.durationSeconds
          ));
        }
      }
      if (outputs.length === 0) throw new Error('智谱任务完成但未返回视频地址');
      return { adapter: 'zhipu', outputs, remoteTaskId: taskId };
    }
  }
  throw new Error('智谱视频生成轮询超时');
}

async function runOpenAiVideo(
  req: MediaGenerationRequest,
  effectiveKey: string
): Promise<MediaGenerationResult> {
  const base = trimSlash(req.provider.baseUrl);
  const submitUrl = `${base}/videos`;
  const headers = buildProviderHeaders(req.provider, effectiveKey);
  const bodyObj: Record<string, Object> = {};
  bodyObj['model'] = req.modelId;
  bodyObj['prompt'] = req.prompt;
  bodyObj['size'] = `${req.params.width}x${req.params.height}`;
  bodyObj['seconds'] = String(req.params.durationSeconds || 4);

  req.onProgress?.('正在提交视频生成任务…');
  const submitJson = await httpJsonRequest(
    http.RequestMethod.POST, submitUrl, headers, req.provider, req.proxyPassword, JSON.stringify(bodyObj)
  );
  const taskId = asString(submitJson['id']);
  if (!taskId) throw new Error('未返回视频任务 ID');
  req.onProgress?.(`正在渲染视频 (${taskId.slice(0, 8)})…`, taskId);

  const pollUrl = `${base}/videos/${encodeURIComponent(taskId)}`;
  for (let attempt = 0; attempt < 160; attempt++) {
    if (req.isCancelled?.()) throw new Error('已取消生成任务');
    await sleepMs(3000);
    if (req.isCancelled?.()) throw new Error('已取消生成任务');
    const poll = await httpJsonRequest(http.RequestMethod.GET, pollUrl, headers, req.provider, req.proxyPassword);
    const status = asString(poll['status']).toLowerCase();
    if (status === 'failed' || status === 'cancelled') {
      const errObj = asRecord(poll['error']);
      throw new Error(asString(errObj?.['message']) || '视频生成失败');
    }
    if (status === 'completed' || status === 'succeeded') {
      const directUrl = asString(poll['url']) || asString(poll['video_url']);
      const dlUrl = directUrl || `${base}/videos/${encodeURIComponent(taskId)}/content`;
      const dlHeaders: Record<string, string> = {};
      if (!directUrl && effectiveKey) {
        dlHeaders['Authorization'] = `Bearer ${effectiveKey}`;
      }
      mergeCustomHeaders(dlHeaders, req.provider.customHeaders);
      const item = await downloadMediaToFile(
        dlUrl, req.filesDir, 'video', req.provider, req.proxyPassword, dlHeaders,
        req.params.width, req.params.height, req.params.durationSeconds
      );
      return { adapter: 'openai_videos', outputs: [item], remoteTaskId: taskId };
    }
  }
  throw new Error('视频生成超时');
}

async function runGeminiVeo(
  req: MediaGenerationRequest,
  effectiveKey: string
): Promise<MediaGenerationResult> {
  const base = geminiBaseAndOrigin(req.provider.baseUrl);
  const submitUrl = `${base}/models/${encodeURIComponent(req.modelId)}:predictLongRunning`;
  const headers = buildProviderHeaders(req.provider, effectiveKey);
  const inst: Record<string, Object> = {};
  inst['prompt'] = req.prompt;
  if (req.referenceImage && req.referenceImage.dataBase64) {
    const imgObj: Record<string, Object> = {};
    imgObj['bytesBase64Encoded'] = req.referenceImage.dataBase64;
    imgObj['mimeType'] = req.referenceImage.mime || 'image/png';
    inst['image'] = imgObj;
  }
  const pObj: Record<string, Object> = {};
  pObj['aspectRatio'] = req.params.aspectRatio || '16:9';
  pObj['durationSeconds'] = Math.max(4, Math.min(8, req.params.durationSeconds || 5));
  const bodyObj: Record<string, Object> = {};
  bodyObj['instances'] = [inst];
  bodyObj['parameters'] = pObj;

  req.onProgress?.('正在提交 Veo 视频任务…');
  const op = await httpJsonRequest(
    http.RequestMethod.POST, submitUrl, headers, req.provider, req.proxyPassword, JSON.stringify(bodyObj)
  );
  const opName = asString(op['name']);
  if (!opName) throw new Error('Veo 未返回操作名');
  req.onProgress?.('Veo 渲染中…', opName);

  const origin = geminiOriginOnly(req.provider.baseUrl);
  const pollUrl = opName.startsWith('http')
    ? opName
    : `${origin}/${opName.startsWith('v1') ? opName : 'v1beta/' + opName.replace(/^\/+/, '')}`;
  for (let attempt = 0; attempt < 160; attempt++) {
    if (req.isCancelled?.()) throw new Error('已取消生成任务');
    await sleepMs(3000);
    if (req.isCancelled?.()) throw new Error('已取消生成任务');
    const statusJson = await httpJsonRequest(http.RequestMethod.GET, pollUrl, headers, req.provider, req.proxyPassword);
    if (statusJson['done'] === true) {
      const errRec = asRecord(statusJson['error']);
      if (errRec) {
        throw new Error(asString(errRec['message']) || 'Veo 生成失败');
      }
      const respObj = asRecord(statusJson['response']);
      const vidResp = asRecord(respObj?.['generateVideoResponse']);
      const samples = asArray(vidResp?.['generatedSamples']);
      const outputs: MediaOutputItem[] = [];
      for (let i = 0; i < samples.length; i++) {
        const videoObj = asRecord(asRecord(samples[i])?.['video']);
        const uri = asString(videoObj?.['uri']);
        if (uri) {
          const dlHeaders: Record<string, string> = {};
          if (effectiveKey) dlHeaders['x-goog-api-key'] = effectiveKey;
          outputs.push(await downloadMediaToFile(
            uri, req.filesDir, 'video', req.provider, req.proxyPassword, dlHeaders,
            req.params.width, req.params.height, req.params.durationSeconds
          ));
        }
      }
      if (outputs.length === 0) throw new Error('Veo 完成但未返回视频样本');
      return { adapter: 'gemini_veo', outputs, remoteTaskId: opName };
    }
  }
  throw new Error('Veo 视频生成超时');
}

export async function executeMediaGeneration(req: MediaGenerationRequest): Promise<MediaGenerationResult> {
  const effectiveKey = resolveEffectiveApiKey(req.provider, req.apiKey);
  const adapter = detectMediaAdapterFamily(req.provider, req.modelId, req.mode);
  if (req.mode === 'video') {
    if (adapter === 'gemini_veo') return runGeminiVeo(req, effectiveKey);
    if (adapter === 'ark') return runArkVideo(req, effectiveKey);
    if (adapter === 'dashscope') return runDashScopeMedia(req, effectiveKey);
    if (adapter === 'zhipu') return runZhipuVideo(req, effectiveKey);
    return runOpenAiVideo(req, effectiveKey);
  }
  if (adapter === 'gemini_imagen') return runGeminiImagen(req, effectiveKey);
  if (adapter === 'gemini_native_image') return runGeminiNativeImage(req, effectiveKey);
  if (adapter === 'dashscope') return runDashScopeMedia(req, effectiveKey);
  if (adapter === 'chat_completions') return runChatCompletionsImage(req, effectiveKey);
  return runOpenAiLikeImage(req, adapter, effectiveKey);
}

export async function enhanceMediaPrompt(
  provider: Provider,
  apiKey: string,
  modelId: string,
  rawPrompt: string,
  mode: MediaMode,
  proxyPassword?: string
): Promise<string> {
  const sys = mode === 'video'
    ? '你是专业的 AI 视频导演提示词工程师。将用户的简短创意扩写为画面连贯、镜头语言清晰、光线材质具体的高质量视频生成提示词。只返回润色后的提示词正文，不要解释或加引号。'
    : '你是专业的 AI 绘画提示词工程师。将用户的简短描述润色为构图明确、光影细节丰富、质感清晰的图像生成提示词。保留原始语言与核心主体，只返回润色后的提示词正文，不要解释或加引号。';
  const out = await completeOnce(provider, apiKey, sys, rawPrompt.trim(), modelId, 600, proxyPassword);
  return out.trim();
}
