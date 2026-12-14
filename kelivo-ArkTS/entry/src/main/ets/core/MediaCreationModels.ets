import { ModelSpec, Provider, extractUrlHost } from './Models';
import { isArkProvider, isDashScopeProvider, isGrokProvider, isZhipuProvider } from './BuiltinSearch';

export type MediaMode = 'image' | 'video';

export type MediaTaskStatus = 'queued' | 'running' | 'succeeded' | 'failed';

export type MediaAdapterFamily =
  'openai_images' |
  'openai_videos' |
  'gemini_imagen' |
  'gemini_native_image' |
  'gemini_veo' |
  'ark' |
  'dashscope' |
  'siliconflow' |
  'zhipu' |
  'grok' |
  'chat_completions';

export interface MediaPixelSize {
  width: number;
  height: number;
}

export interface MediaAspectRatioOption {
  id: string;
  label: string;
  ratio: string;
  width: number;
  height: number;
}

export interface MediaReferenceImage {
  name: string;
  mime: string;
  filePath?: string;
  dataBase64?: string;
}

export interface MediaGenerationParams {
  aspectRatio: string;
  width: number;
  height: number;
  imageCount: number;
  durationSeconds: number;
  resolution: string;
  quality: string;
  negativePrompt: string;
  seed?: number;
  promptOptimize?: boolean;
}

export interface MediaOutputItem {
  id: string;
  kind: MediaMode;
  mime: string;
  filePath?: string;
  remoteUrl?: string;
  width?: number;
  height?: number;
  durationSeconds?: number;
}

export interface MediaBatchRecord {
  id: string;
  topicId: string;
  mode: MediaMode;
  providerId: string;
  providerName: string;
  modelId: string;
  prompt: string;
  enhancedPrompt?: string;
  params: MediaGenerationParams;
  status: MediaTaskStatus;
  error?: string;
  outputs: MediaOutputItem[];
  remoteTaskId?: string;
  createdAt: number;
  updatedAt: number;
  durationMs?: number;
}

export interface MediaTopic {
  id: string;
  title: string;
  mode: MediaMode;
  createdAt: number;
  updatedAt: number;
}

export function defaultMediaTopics(): MediaTopic[] {
  const now = Date.now();
  return [
    {
      id: 'media-topic-image-default',
      title: '灵感图像画廊',
      mode: 'image',
      createdAt: now,
      updatedAt: now
    },
    {
      id: 'media-topic-video-default',
      title: '动态视频工坊',
      mode: 'video',
      createdAt: now,
      updatedAt: now
    }
  ];
}

export function aspectRatioToPixelSize(
  ratio: string,
  mode: MediaMode,
  resolution: string = 'standard'
): MediaPixelSize {
  const norm = ratio.trim() || (mode === 'video' ? '16:9' : '1:1');
  const res = resolution.trim().toLowerCase();
  if (mode === 'video') {
    const scale = res === '1080p' ? 1.5 : (res === '480p' ? 0.6667 : 1.0);
    let baseW = 1280;
    let baseH = 720;
    if (norm === '9:16') {
      baseW = 720;
      baseH = 1280;
    } else if (norm === '1:1') {
      baseW = 720;
      baseH = 720;
    } else if (norm === '4:3') {
      baseW = 960;
      baseH = 720;
    } else if (norm === '3:4') {
      baseW = 720;
      baseH = 960;
    } else if (norm === '21:9') {
      baseW = 1680;
      baseH = 720;
    }
    return {
      width: Math.max(256, Math.round((baseW * scale) / 2) * 2),
      height: Math.max(256, Math.round((baseH * scale) / 2) * 2)
    };
  }
  const hiScale = res === '2k' || res === 'hd' ? 1.5 : 1.0;
  let w = 1024;
  let h = 1024;
  if (norm === '16:9') {
    w = 1344;
    h = 768;
  } else if (norm === '9:16') {
    w = 768;
    h = 1344;
  } else if (norm === '4:3') {
    w = 1152;
    h = 864;
  } else if (norm === '3:4') {
    w = 864;
    h = 1152;
  } else if (norm === '3:2') {
    w = 1248;
    h = 832;
  } else if (norm === '2:3') {
    w = 832;
    h = 1248;
  } else if (norm === '21:9') {
    w = 1536;
    h = 640;
  }
  return {
    width: Math.round((w * hiScale) / 8) * 8,
    height: Math.round((h * hiScale) / 8) * 8
  };
}

export function aspectRatioOptionsForMode(mode: MediaMode): MediaAspectRatioOption[] {
  const ratios: string[] = mode === 'video'
    ? ['16:9', '9:16', '1:1', '4:3', '3:4', '21:9']
    : ['1:1', '16:9', '9:16', '4:3', '3:4', '3:2', '2:3', '21:9'];
  return ratios.map((ratio: string): MediaAspectRatioOption => {
    const px = aspectRatioToPixelSize(ratio, mode);
    return {
      id: ratio,
      label: ratio,
      ratio,
      width: px.width,
      height: px.height
    };
  });
}

export function defaultMediaParams(mode: MediaMode): MediaGenerationParams {
  const ratio = mode === 'video' ? '16:9' : '1:1';
  const resolution = mode === 'video' ? '720p' : 'standard';
  const px = aspectRatioToPixelSize(ratio, mode, resolution);
  return {
    aspectRatio: ratio,
    width: px.width,
    height: px.height,
    imageCount: 1,
    durationSeconds: 5,
    resolution,
    quality: 'standard',
    negativePrompt: '',
    promptOptimize: true
  };
}

export function isModelImageCapable(spec: ModelSpec): boolean {
  if (spec.mediaMode === 'video') return false;
  if (spec.mediaMode === 'image' || spec.imageGen || spec.modelType === 'image') return true;
  if (spec.outputModalities && spec.outputModalities.indexOf('image') >= 0) return true;
  return /(gpt-image|chatgpt-image|dall-e|imagen-|flux|seedream|seededit|qwen-image|wanx|wan2\.\d+-image|wan2\.\d+-t2i|kolors|glm-image|cogview|nano-banana|nanobanana|grok-2-image|grok-imagine|-image(?:$|-))/i.test(spec.id);
}

export function isModelVideoCapable(spec: ModelSpec): boolean {
  if (spec.mediaMode === 'video') return true;
  if (spec.mediaMode === 'image') return false;
  return /(sora-|veo-|cogvideo|kling|minimax-h|happyhorse-|wan[23]\..*(?:t2v|i2v|kf2v)|wan[23]\.\d+-v|seedance|-t2v(?:-|$)|-i2v(?:-|$)|kf2v)/i.test(spec.id);
}

export function isSiliconFlowProvider(provider: Provider): boolean {
  const host = extractUrlHost(provider.baseUrl);
  const id = provider.id.toLowerCase();
  const name = provider.name.toLowerCase();
  return host.includes('siliconflow') || id.includes('siliconflow') || name.includes('硅基');
}

export function detectMediaAdapterFamily(
  provider: Provider,
  modelId: string,
  mode: MediaMode
): MediaAdapterFamily {
  const lower = (modelId || provider.model || '').trim().toLowerCase();
  if (mode === 'video') {
    if (/(^|\/)sora-/i.test(lower)) {
      return 'openai_videos';
    }
    if (provider.family === 'gemini' || provider.family === 'vertex' || /(^|\/)veo-/i.test(lower)) {
      return 'gemini_veo';
    }
    if (isArkProvider(provider) || /seedance|doubao/i.test(lower)) {
      return 'ark';
    }
    if (isDashScopeProvider(provider) || /(^|\/)wan\d|t2v|i2v|kf2v/i.test(lower)) {
      return 'dashscope';
    }
    if (isZhipuProvider(provider) || /cogvideo/i.test(lower)) {
      return 'zhipu';
    }
    return 'openai_videos';
  }

  if (/(^|\/)imagen-/i.test(lower)) {
    return 'gemini_imagen';
  }
  if (provider.family === 'gemini' || provider.family === 'vertex' || (/gemini-/i.test(lower) && /image/i.test(lower))) {
    return 'gemini_native_image';
  }
  if (isGrokProvider(provider) || /^grok-/i.test(lower)) {
    return 'grok';
  }
  if (isArkProvider(provider) || /seedream|seededit/i.test(lower)) {
    return 'ark';
  }
  if (isDashScopeProvider(provider) || /wanx|wan2\.|qwen-image/i.test(lower)) {
    return 'dashscope';
  }
  if (isSiliconFlowProvider(provider) || /kolors|flux/i.test(lower)) {
    return 'siliconflow';
  }
  if (isZhipuProvider(provider) || /cogview|glm-image/i.test(lower)) {
    return 'zhipu';
  }
  if (
    (/nano-?banana/i.test(lower) || /-image(?:$|-)/i.test(lower)) &&
    !/(gpt-image|chatgpt-image|dall-e)/i.test(lower)
  ) {
    return 'chat_completions';
  }
  return 'openai_images';
}

export function mediaAdapterLabel(adapter: MediaAdapterFamily): string {
  if (adapter === 'openai_images') return 'OpenAI Images';
  if (adapter === 'openai_videos') return 'OpenAI Sora';
  if (adapter === 'gemini_imagen') return 'Gemini Imagen';
  if (adapter === 'gemini_native_image') return 'Gemini Image';
  if (adapter === 'gemini_veo') return 'Gemini Veo';
  if (adapter === 'ark') return '火山方舟 Ark';
  if (adapter === 'dashscope') return '百炼 DashScope';
  if (adapter === 'siliconflow') return 'SiliconFlow';
  if (adapter === 'zhipu') return '智谱 BigModel';
  if (adapter === 'grok') return 'xAI Grok';
  return 'Chat Image';
}

export function normalizeMediaTopicTitle(prompt: string, fallback: string = '新创作主题'): string {
  const clean = prompt.replace(/\s+/g, ' ').trim();
  if (!clean) return fallback;
  return clean.length > 24 ? clean.slice(0, 24) + '…' : clean;
}
