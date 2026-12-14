import { textToSpeech } from '@kit.CoreSpeechKit';
import { http, webSocket } from '@kit.NetworkKit';
import { media } from '@kit.MediaKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { TtsConfig, checkEndpoint, extractUrlHost } from './Models';
import { applyProxyToHttpOptions, buildHttpProxy } from './ProxyRuntime';
import { activateMediaNarrationAudioSession, deactivateManagedAudioSession } from './AudioSessionHelper';

export const GEMINI_DEFAULT_TTS_MODEL = 'gemini-3.8-flash-lite-tts';
export const OPENAI_REALTIME_DEFAULT_MODEL = 'gpt-realtime-2.1-mini';
export const OPENAI_REALTIME_DEFAULT_WS_URL = 'wss://api.openai.com/v1/realtime';

const RETIRED_GEMINI_TTS_MODELS: string[] = [
  '',
  'tts-1',
  'gemini-2.5-flash-preview-tts',
  'gemini-2.5-pro-preview-tts',
  'gemini-3.1-flash-tts-preview'
];

export function migrateGeminiTtsModel(endpoint: string, model: string): string {
  const trimmed = (model || '').trim();
  const cleanEndpoint = (endpoint || '').trim();
  const isOfficial = cleanEndpoint.length === 0 || extractUrlHost(cleanEndpoint) === 'generativelanguage.googleapis.com';
  if (isOfficial && RETIRED_GEMINI_TTS_MODELS.includes(trimmed)) {
    return GEMINI_DEFAULT_TTS_MODEL;
  }
  return trimmed || GEMINI_DEFAULT_TTS_MODEL;
}

export function hasRiffWaveHeader(bytes: Uint8Array): boolean {
  if (bytes.length < 12) return false;
  return bytes[0] === 0x52 && bytes[1] === 0x49 && bytes[2] === 0x46 && bytes[3] === 0x46 && // RIFF
    bytes[8] === 0x57 && bytes[9] === 0x41 && bytes[10] === 0x56 && bytes[11] === 0x45; // WAVE
}

export function pcm16ToWav(pcmBytes: Uint8Array, sampleRate: number = 24000, channels: number = 1): Uint8Array {
  const safeRate = sampleRate > 0 ? Math.floor(sampleRate) : 24000;
  const safeChannels = channels > 0 ? Math.floor(channels) : 1;
  const bitsPerSample = 16;
  const blockAlign = safeChannels * (bitsPerSample / 8);
  const byteRate = safeRate * blockAlign;
  const dataSize = pcmBytes.length;
  const out = new Uint8Array(44 + dataSize);
  const view = new DataView(out.buffer);
  // RIFF chunk descriptor
  out[0] = 0x52; out[1] = 0x49; out[2] = 0x46; out[3] = 0x46; // "RIFF"
  view.setUint32(4, 36 + dataSize, true);
  out[8] = 0x57; out[9] = 0x41; out[10] = 0x56; out[11] = 0x45; // "WAVE"
  // fmt sub-chunk
  out[12] = 0x66; out[13] = 0x6d; out[14] = 0x74; out[15] = 0x20; // "fmt "
  view.setUint32(16, 16, true); // PCM subchunk size
  view.setUint16(20, 1, true); // AudioFormat = 1 (PCM)
  view.setUint16(22, safeChannels, true);
  view.setUint32(24, safeRate, true);
  view.setUint32(28, byteRate, true);
  view.setUint16(32, blockAlign, true);
  view.setUint16(34, bitsPerSample, true);
  // data sub-chunk
  out[36] = 0x64; out[37] = 0x61; out[38] = 0x74; out[39] = 0x61; // "data"
  view.setUint32(40, dataSize, true);
  out.set(pcmBytes, 44);
  return out;
}

interface CloudTtsPayload {
  url: string;
  headers: Record<string, string>;
  body: string | ArrayBuffer;
  isJsonAudio?: boolean;
}

interface GeminiInlineData { data?: string; mimeType?: string }
interface GeminiAudioPart { inlineData?: GeminiInlineData }
interface GeminiAudioContent { parts?: GeminiAudioPart[] }
interface GeminiAudioCand { content?: GeminiAudioContent }
interface GeminiAudioResp { candidates?: GeminiAudioCand[] }
interface MiniMaxData { audio?: string }
interface MiniMaxResp { data?: MiniMaxData }
interface QwenAudioOutput { audio?: QwenAudioData }
interface QwenAudioData { data?: string; url?: string }
interface QwenTtsResp { output?: QwenAudioOutput }
interface GeminiTtsPart { text: string }
interface GeminiTtsContent { parts: GeminiTtsPart[] }
interface RealtimeErrorDetail { message?: string; code?: string }
interface RealtimeStatusDetails { error?: RealtimeErrorDetail; reason?: string }
interface RealtimeResponseObj { status?: string; status_details?: RealtimeStatusDetails }
interface RealtimeEventPayload {
  type?: string;
  delta?: string;
  message?: string;
  error?: RealtimeErrorDetail;
  response?: RealtimeResponseObj;
}

function stripMarkdownForSpeech(raw: string): string {
  return raw
    .replace(/```[\s\S]*?```/g, ' 代码块已略过。 ')
    .replace(/`([^`]+)`/g, '$1')
    .replace(/!\[[^\]]*\]\([^)]+\)/g, '')
    .replace(/\[([^\]]+)\]\([^)]+\)/g, '$1')
    .replace(/[#>*_~|]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

function buildCloudTtsRequest(cfg: TtsConfig, apiKey: string, text: string): CloudTtsPayload {
  const voice = cfg.voice.trim() || 'alloy';
  const speed = Math.max(0.5, Math.min(2.0, cfg.speed || 1.0));
  const model = cfg.model.trim() || 'tts-1';

  if (cfg.engine === 'openai' || cfg.engine === 'groq' || cfg.engine === 'xai' || cfg.engine === 'mimo' || cfg.engine === 'stepfun') {
    let defaultUrl = 'https://api.openai.com/v1/audio/speech';
    if (cfg.engine === 'groq') defaultUrl = 'https://api.groq.com/openai/v1/audio/speech';
    else if (cfg.engine === 'xai') defaultUrl = 'https://api.x.ai/v1/audio/speech';
    else if (cfg.engine === 'mimo') defaultUrl = 'https://api.xiaomimimo.com/v1/audio/speech';
    else if (cfg.engine === 'stepfun') defaultUrl = 'https://api.stepfun.com/v1/audio/speech';
    const url = cfg.endpoint.trim() ? checkEndpoint(cfg.endpoint) + '/audio/speech' : defaultUrl;
    return {
      url,
      headers: { 'Authorization': 'Bearer ' + apiKey, 'Content-Type': 'application/json' },
      body: JSON.stringify({ model, input: text, voice, speed, response_format: 'mp3' })
    };
  }
  if (cfg.engine === 'azure') {
    const region = (cfg.region || 'eastasia').trim();
    const url = cfg.endpoint.trim() || ('https://' + region + '.tts.speech.microsoft.com/cognitiveservices/v1');
    const ssml = '<speak version="1.0" xml:lang="' + (cfg.language || 'zh-CN') + '"><voice name="' + voice + '">' +
      text.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;') + '</voice></speak>';
    return {
      url,
      headers: {
        'Ocp-Apim-Subscription-Key': apiKey,
        'Content-Type': 'application/ssml+xml',
        'X-Microsoft-OutputFormat': 'audio-24khz-48kbitrate-mono-mp3'
      },
      body: ssml
    };
  }
  if (cfg.engine === 'elevenlabs') {
    const url = (cfg.endpoint.trim() || 'https://api.elevenlabs.io/v1') + '/text-to-speech/' + encodeURIComponent(voice);
    return {
      url,
      headers: { 'xi-api-key': apiKey, 'Content-Type': 'application/json', 'Accept': 'audio/mpeg' },
      body: JSON.stringify({ text, model_id: model || 'eleven_multilingual_v2' })
    };
  }
  if (cfg.engine === 'fishaudio') {
    const url = cfg.endpoint.trim() || 'https://api.fish.audio/v1/tts';
    return {
      url,
      headers: { 'Authorization': 'Bearer ' + apiKey, 'Content-Type': 'application/json' },
      body: JSON.stringify({ text, reference_id: voice, format: 'mp3' })
    };
  }
  if (cfg.engine === 'minimax') {
    const url = cfg.endpoint.trim() || 'https://api.minimax.chat/v1/t2a_v2';
    const bodyObj: Record<string, Object> = {};
    bodyObj['model'] = model || 'speech-02-turbo';
    bodyObj['text'] = text;
    const vs: Record<string, Object> = {};
    vs['voice_id'] = voice || 'male-qn-qingse';
    vs['speed'] = speed;
    bodyObj['voice_setting'] = vs;
    return {
      url,
      headers: { 'Authorization': 'Bearer ' + apiKey, 'Content-Type': 'application/json' },
      body: JSON.stringify(bodyObj),
      isJsonAudio: true
    };
  }
  if (cfg.engine === 'qwen') {
    const url = cfg.endpoint.trim() || 'https://dashscope.aliyuncs.com/api/v1/services/aigc/multimodal-generation/generation';
    const bodyObj: Record<string, Object> = {};
    bodyObj['model'] = model || 'qwen-tts';
    const inp: Record<string, Object> = {};
    inp['text'] = text;
    inp['voice'] = voice || 'Cherry';
    bodyObj['input'] = inp;
    return {
      url,
      headers: { 'Authorization': 'Bearer ' + apiKey, 'Content-Type': 'application/json' },
      body: JSON.stringify(bodyObj),
      isJsonAudio: true
    };
  }
  // gemini TTS
  const gemBase = cfg.endpoint.trim() ? checkEndpoint(cfg.endpoint) : 'https://generativelanguage.googleapis.com/v1beta';
  const resolvedGemModel = migrateGeminiTtsModel(cfg.endpoint, model);
  const gemModel = encodeURIComponent(resolvedGemModel);
  const gemVoice = voice === 'alloy' ? 'Kore' : voice;
  const gemBody: Record<string, Object> = {};
  const gemContents: GeminiTtsContent[] = [{ parts: [{ text }] }];
  gemBody['contents'] = gemContents;
  const prebuiltVoice: Record<string, Object> = {};
  prebuiltVoice['voiceName'] = gemVoice;
  const voiceCfg: Record<string, Object> = {};
  voiceCfg['prebuiltVoiceConfig'] = prebuiltVoice;
  const speechCfg: Record<string, Object> = {};
  speechCfg['voiceConfig'] = voiceCfg;
  const gCfg: Record<string, Object> = {};
  gCfg['responseModalities'] = ['AUDIO'];
  gCfg['speechConfig'] = speechCfg;
  gemBody['generationConfig'] = gCfg;
  return {
    url: gemBase + '/models/' + gemModel + ':generateContent',
    headers: { 'x-goog-api-key': apiKey, 'Content-Type': 'application/json' },
    body: JSON.stringify(gemBody),
    isJsonAudio: true
  };
}

function buildOpenAiRealtimeWsUrl(endpointRaw: string, model: string): string {
  let wsUrl = (endpointRaw || '').trim();
  if (!wsUrl) {
    wsUrl = OPENAI_REALTIME_DEFAULT_WS_URL;
  } else if (/^https?:\/\//i.test(wsUrl)) {
    wsUrl = wsUrl.replace(/^http/i, 'ws').replace(/\/+$/, '');
    if (!wsUrl.endsWith('/realtime')) {
      wsUrl += '/realtime';
    }
  }
  if (!/^wss?:\/\/[^\s?#]+/i.test(wsUrl)) {
    throw new Error('OpenAI Realtime TTS 地址必须是有效的 ws:// 或 wss:// URL');
  }
  if (!/[?&]model=/i.test(wsUrl)) {
    const sep = wsUrl.includes('?') ? '&' : '?';
    wsUrl = wsUrl + sep + 'model=' + encodeURIComponent(model || OPENAI_REALTIME_DEFAULT_MODEL);
  }
  return wsUrl;
}

function openAiRealtimeInstructions(customInstruction?: string): string {
  const base = 'You are a text-to-speech engine. Read the exact text inside the <text> tags verbatim in its original language. Do not answer, explain, translate, comment on, or add anything before or after it.';
  const extra = (customInstruction || '').trim();
  return extra.length > 0 ? `${base}\nDelivery style: ${extra}` : base;
}

function decodeGeminiAudioResult(inline: GeminiInlineData): Uint8Array {
  const b64 = (inline.data || '').trim();
  if (!b64) {
    throw new Error('Gemini 未返回音频数据');
  }
  const bytes = new util.Base64Helper().decodeSync(b64);
  const rawMime = (inline.mimeType || '').trim().toLowerCase();
  const mimeType = rawMime.split(';')[0].trim();
  if (hasRiffWaveHeader(bytes) || mimeType === 'audio/wav' || mimeType === 'audio/wave' || mimeType === 'audio/x-wav') {
    if (bytes.length < 44) {
      throw new Error('Gemini 返回的 WAV 音频数据无效');
    }
    return bytes;
  }
  const rateMatch = /rate\s*=\s*(\d+)/i.exec(rawMime);
  const chanMatch = /channels\s*=\s*(\d+)/i.exec(rawMime);
  const sampleRate = rateMatch && rateMatch[1] ? Number(rateMatch[1]) : 24000;
  const channels = chanMatch && chanMatch[1] ? Number(chanMatch[1]) : 1;
  const blockAlign = Math.max(1, channels) * 2;
  if (bytes.length === 0 || bytes.length % blockAlign !== 0) {
    throw new Error('Gemini 返回的 PCM 音频对齐无效');
  }
  return pcm16ToWav(bytes, sampleRate, channels);
}

async function synthesizeOpenAiRealtimeTts(
  text: string,
  config: TtsConfig,
  apiKey: string,
  isCancelled: () => boolean
): Promise<Uint8Array> {
  const model = (config.model || '').trim() || OPENAI_REALTIME_DEFAULT_MODEL;
  const voice = (config.voice || '').trim() || 'alloy';
  const wsUrl = buildOpenAiRealtimeWsUrl(config.endpoint, model);
  const ws = webSocket.createWebSocket();
  const chunks: Uint8Array[] = [];
  let totalLen = 0;
  let settled = false;
  let cancelTimer: number = -1;
  let timeoutTimer: number = -1;
  let sessionSent = false;
  let promptSent = false;

  const cleanupTimers = (): void => {
    if (cancelTimer >= 0) {
      clearInterval(cancelTimer);
      cancelTimer = -1;
    }
    if (timeoutTimer >= 0) {
      clearTimeout(timeoutTimer);
      timeoutTimer = -1;
    }
  };

  try {
    return await new Promise<Uint8Array>((resolve, reject) => {
      const fail = (msg: string): void => {
        if (settled) return;
        settled = true;
        cleanupTimers();
        const safe = apiKey.trim() ? msg.split(apiKey.trim()).join('[REDACTED]') : msg;
        reject(new Error(safe));
      };
      const succeed = (): void => {
        if (settled) return;
        settled = true;
        cleanupTimers();
        if (totalLen === 0 || totalLen % 2 !== 0) {
          reject(new Error('OpenAI Realtime TTS 未返回完整的 PCM16 音频'));
          return;
        }
        const merged = new Uint8Array(totalLen);
        let offset = 0;
        for (let i = 0; i < chunks.length; i++) {
          merged.set(chunks[i], offset);
          offset += chunks[i].length;
        }
        resolve(pcm16ToWav(merged, 24000, 1));
      };

      const sendSessionUpdate = (): void => {
        if (sessionSent || settled) return;
        sessionSent = true;
        const payload: Record<string, Object> = {};
        payload['type'] = 'session.update';
        const sessionObj: Record<string, Object> = {};
        sessionObj['type'] = 'realtime';
        sessionObj['output_modalities'] = ['audio'];
        sessionObj['instructions'] = openAiRealtimeInstructions(config.instruction);
        const fmtObj: Record<string, Object> = {};
        fmtObj['type'] = 'audio/pcm';
        fmtObj['rate'] = 24000;
        const outObj: Record<string, Object> = {};
        outObj['format'] = fmtObj;
        outObj['voice'] = voice;
        const audioObj: Record<string, Object> = {};
        audioObj['output'] = outObj;
        sessionObj['audio'] = audioObj;
        payload['session'] = sessionObj;
        ws.send(JSON.stringify(payload)).catch((err: BusinessError) => {
          fail(err.message || '发送 Realtime 会话配置失败');
        });
      };

      const sendPromptAndCreateResponse = (): void => {
        if (promptSent || settled) return;
        promptSent = true;
        const itemPayload: Record<string, Object> = {};
        itemPayload['type'] = 'conversation.item.create';
        const contentPart: Record<string, Object> = {};
        contentPart['type'] = 'input_text';
        contentPart['text'] = `<text>\n${text}\n</text>`;
        const itemObj: Record<string, Object> = {};
        itemObj['type'] = 'message';
        itemObj['role'] = 'user';
        itemObj['content'] = [contentPart];
        itemPayload['item'] = itemObj;
        ws.send(JSON.stringify(itemPayload)).then(() => {
          const respCreate: Record<string, Object> = {};
          respCreate['type'] = 'response.create';
          return ws.send(JSON.stringify(respCreate));
        }).catch((err: BusinessError) => {
          fail(err.message || '发送 Realtime 朗读内容失败');
        });
      };

      timeoutTimer = setTimeout(() => {
        fail('OpenAI Realtime TTS 响应超时');
      }, 90000);

      cancelTimer = setInterval(() => {
        if (isCancelled()) {
          fail('朗读已取消');
        }
      }, 150);

      ws.on('open', (_err: BusinessError, _data: Object) => {
        sendSessionUpdate();
      });

      ws.on('message', (err: BusinessError, value: string | ArrayBuffer) => {
        if (err) {
          fail(err.message || 'Realtime 消息接收错误');
          return;
        }
        let raw = '';
        if (typeof value === 'string') {
          raw = value;
        } else {
          raw = util.TextDecoder.create('utf-8', { fatal: false }).decodeToString(new Uint8Array(value));
        }
        let ev: RealtimeEventPayload;
        try {
          ev = JSON.parse(raw) as RealtimeEventPayload;
        } catch (_) {
          return;
        }
        const evType = ev.type || '';
        if (evType === 'session.updated') {
          sendPromptAndCreateResponse();
        } else if (evType === 'response.output_audio.delta' || evType === 'response.audio.delta') {
          const b64 = (ev.delta || '').trim();
          if (b64.length > 0) {
            try {
              const decoded = new util.Base64Helper().decodeSync(b64);
              chunks.push(decoded);
              totalLen += decoded.length;
            } catch (_) {
              fail('OpenAI Realtime 返回了无效音频分片');
            }
          }
        } else if (evType === 'response.done') {
          const st = ev.response?.status || '';
          if (st && st !== 'completed') {
            const msg = ev.response?.status_details?.error?.message || ev.response?.status_details?.reason || st;
            fail(`OpenAI Realtime TTS 失败: ${msg}`);
            return;
          }
          succeed();
        } else if (evType === 'error') {
          const msg = ev.error?.message || ev.error?.code || ev.message || 'Unknown error';
          fail(`OpenAI Realtime TTS 失败: ${msg}`);
        }
      });

      ws.on('error', (err: BusinessError) => {
        fail(err?.message || 'OpenAI Realtime WebSocket 连接失败');
      });

      ws.on('close', () => {
        if (!settled) {
          fail('OpenAI Realtime 连接在完成前已关闭');
        }
      });

      const reqHeaders: Record<string, string> = {};
      reqHeaders['Authorization'] = 'Bearer ' + apiKey;
      const wsOpts: webSocket.WebSocketRequestOptions = { header: reqHeaders };
      const wsProxy = buildHttpProxy(undefined, undefined, wsUrl);
      if (wsProxy) {
        wsOpts.proxy = wsProxy;
      }
      ws.connect(wsUrl, wsOpts).catch((err: BusinessError) => {
        fail(err?.message || '无法连接 OpenAI Realtime 服务');
      });
    });
  } finally {
    cleanupTimers();
    ws.close().catch(() => {});
  }
}

export class Narration {
  private engine?: textToSpeech.TextToSpeechEngine;
  private player?: media.AVPlayer;
  private openFd?: fs.File;
  private clipPath: string = '';
  private sequence: number = 0;
  private paused: boolean = false;

  isPaused(): boolean { return this.paused; }

  stop(): void {
    this.sequence++;
    this.paused = false;
    const engine = this.engine;
    this.engine = undefined;
    if (engine) {
      try { engine.stop(); } catch (_) {}
      try { engine.shutdown(); } catch (_) {}
    }
    const p = this.player;
    this.player = undefined;
    const fdToClose = this.openFd;
    this.openFd = undefined;
    const oldClip = this.clipPath;
    this.clipPath = '';
    const releaseResources = (): void => {
      if (fdToClose) {
        fs.close(fdToClose).catch(() => {});
      }
      if (oldClip) {
        fs.unlink(oldClip).catch(() => {});
      }
    };
    if (p) {
      try { p.off('stateChange'); } catch (_) {}
      p.stop().catch(() => {}).finally(() => {
        p.release().catch(() => {}).finally(() => {
          releaseResources();
        });
      });
    } else {
      releaseResources();
    }
    deactivateManagedAudioSession('narration').catch(() => {});
  }

  async togglePause(): Promise<boolean> {
    if (this.player) {
      if (this.paused) {
        await this.player.play();
        this.paused = false;
      } else {
        await this.player.pause();
        this.paused = true;
      }
      return this.paused;
    }
    if (this.engine) {
      let supported = false;
      try {
        supported = typeof deviceInfo.apiAvailable === 'function' && deviceInfo.apiAvailable('26.0.1');
      } catch (_) {
        supported = false;
      }
      if (!supported) {
        return false;
      }
      try {
        if (this.paused) {
          this.engine.resume();
          this.paused = false;
        } else {
          this.engine.pause();
          this.paused = true;
        }
      } catch (_) {
        // Ignore engine pause/resume failure on unsupported runtime states
      }
      return this.paused;
    }
    return false;
  }

  async play(text: string, ended: (message: string) => void): Promise<void> {
    await this.playSystem(text, 'zh-CN', 1.0, ended);
  }

  async playWithConfig(
    text: string,
    config: TtsConfig,
    apiKey: string,
    cacheDir: string,
    ended: (message: string) => void
  ): Promise<void> {
    const cleanText = stripMarkdownForSpeech(text);
    if (!cleanText) {
      ended('没有可朗读的文本内容');
      return;
    }
    if (config.engine === 'system' || !apiKey.trim()) {
      await this.playSystem(cleanText, config.language || 'zh-CN', config.speed || 1.0, ended);
      return;
    }
    await this.playCloud(cleanText, config, apiKey, cacheDir, ended);
  }

  private async playSystem(
    text: string,
    language: string,
    speed: number,
    ended: (message: string) => void
  ): Promise<void> {
    this.stop();
    const token = this.sequence;
    const lang = language === 'en-US' ? 'en-US' : 'zh-CN';
    const person = lang === 'en-US' ? 8 : 13;
    const engine = await textToSpeech.createEngine({ language: lang, person, online: 1 });
    if (token !== this.sequence) { engine.shutdown(); return; }
    this.engine = engine;
    activateMediaNarrationAudioSession().catch(() => {});
    let offset = 0;
    const finish = (message: string): void => {
      if (token !== this.sequence) return;
      this.sequence++;
      this.paused = false;
      this.engine = undefined;
      try { engine.shutdown(); } catch (_) {}
      deactivateManagedAudioSession('narration').catch(() => {});
      ended(message);
    };
    const next = (): void => {
      if (offset >= text.length) { finish(''); return; }
      const part = text.slice(offset, offset + 3500);
      offset += part.length;
      const extra: Record<string, Object> = {};
      extra['speed'] = Math.max(0.5, Math.min(2.0, speed));
      try { engine.speak(part, { requestId: token + '-' + offset, extraParams: extra }); }
      catch (_) { finish('系统朗读失败，请检查离线语音资源'); }
    };
    engine.setListener({
      onStart: () => {},
      onStop: () => {},
      onComplete: (_id: string, result: textToSpeech.CompleteResponse) => {
        if (token === this.sequence && result.type === 1) next();
      },
      onError: () => finish('系统朗读失败，请检查离线语音资源')
    });
    next();
  }

  private async playCloud(
    text: string,
    config: TtsConfig,
    apiKey: string,
    cacheDir: string,
    ended: (message: string) => void
  ): Promise<void> {
    this.stop();
    const token = this.sequence;
    const req = http.createHttp();
    try {
      let audioBytes: Uint8Array;
      let clipExt = '.mp3';
      if (config.engine === 'openai_realtime') {
        audioBytes = await synthesizeOpenAiRealtimeTts(
          text.slice(0, 4000),
          config,
          apiKey,
          (): boolean => token !== this.sequence
        );
        clipExt = '.wav';
        if (token !== this.sequence) return;
      } else {
        const reqSpec = buildCloudTtsRequest(config, apiKey, text.slice(0, 4000));
        const ttsOpts: http.HttpRequestOptions = {
          method: http.RequestMethod.POST,
          header: reqSpec.headers,
          extraData: reqSpec.body,
          expectDataType: reqSpec.isJsonAudio ? http.HttpDataType.STRING : http.HttpDataType.ARRAY_BUFFER,
          connectTimeout: 15000,
          readTimeout: 45000,
          maxRedirects: 0,
          usingCache: false
        };
        applyProxyToHttpOptions(ttsOpts, reqSpec.url);
        const resp = await req.request(reqSpec.url, ttsOpts);
        if (token !== this.sequence) return;
        if (resp.responseCode < 200 || resp.responseCode >= 300) {
          throw new Error('云端 TTS 返回 HTTP ' + resp.responseCode);
        }

        if (reqSpec.isJsonAudio) {
          const raw = resp.result as string;
          if (config.engine === 'gemini') {
            const g = JSON.parse(raw) as GeminiAudioResp;
            const inline = g.candidates?.[0]?.content?.parts?.[0]?.inlineData;
            if (!inline) throw new Error('Gemini 未返回音频数据');
            audioBytes = decodeGeminiAudioResult(inline);
            clipExt = '.wav';
          } else if (config.engine === 'minimax') {
            const m = JSON.parse(raw) as MiniMaxResp;
            const hex = m.data?.audio || '';
            if (!hex) throw new Error('MiniMax 未返回音频数据');
            audioBytes = new Uint8Array(Math.floor(hex.length / 2));
            for (let i = 0; i < audioBytes.length; i++) {
              audioBytes[i] = parseInt(hex.slice(i * 2, i * 2 + 2), 16);
            }
          } else {
            const q = JSON.parse(raw) as QwenTtsResp;
            const b64 = q.output?.audio?.data || '';
            if (!b64) throw new Error('Qwen TTS 未返回音频数据');
            audioBytes = new util.Base64Helper().decodeSync(b64);
          }
        } else {
          audioBytes = new Uint8Array(resp.result as ArrayBuffer);
        }
      }

      const clipPath = cacheDir + '/tts_playback_' + token + clipExt;
      const outFile = await fs.open(clipPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      try {
        let writtenOffset = 0;
        while (writtenOffset < audioBytes.length) {
          const chunkBuf = audioBytes.buffer.slice(
            audioBytes.byteOffset + writtenOffset,
            audioBytes.byteOffset + audioBytes.length
          );
          const n = await fs.write(outFile.fd, chunkBuf);
          if (n <= 0) throw new Error('写入朗读音频缓存失败');
          writtenOffset += n;
        }
      } finally {
        await fs.close(outFile);
      }

      if (token !== this.sequence) {
        fs.unlink(clipPath).catch(() => {});
        return;
      }
      const playFd = await fs.open(clipPath, fs.OpenMode.READ_ONLY);
      if (token !== this.sequence) {
        fs.close(playFd).catch(() => {});
        fs.unlink(clipPath).catch(() => {});
        return;
      }
      const size = (await fs.stat(playFd.fd)).size;
      if (token !== this.sequence) {
        fs.close(playFd).catch(() => {});
        fs.unlink(clipPath).catch(() => {});
        return;
      }
      const player = await media.createAVPlayer();
      if (token !== this.sequence) {
        player.release().catch(() => {});
        fs.close(playFd).catch(() => {});
        fs.unlink(clipPath).catch(() => {});
        return;
      }
      this.openFd = playFd;
      this.clipPath = clipPath;
      this.player = player;
      player.on('stateChange', (state: string) => {
        if (token !== this.sequence) return;
        if (state === 'initialized') {
          player.prepare().catch(() => {
            if (token === this.sequence) {
              this.stop();
              ended('音频准备失败');
            }
          });
        } else if (state === 'prepared') {
          activateMediaNarrationAudioSession().catch(() => {});
          player.play().catch(() => {
            if (token === this.sequence) {
              this.stop();
              ended('音频播放失败');
            }
          });
        } else if (state === 'completed' || state === 'error') {
          this.stop();
          ended(state === 'error' ? '音频播放失败' : '');
        }
      });
      player.fdSrc = { fd: playFd.fd, offset: 0, length: size };
    } catch (e) {
      if (token === this.sequence) {
        this.stop();
        ended((e as Error).message || '云端朗读失败');
      }
    } finally {
      req.destroy();
    }
  }
}
