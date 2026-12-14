import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import {
  Attachment,
  ModelSpec,
  Provider,
  Workspace,
  isProviderConfigured,
  providerEnabledModels,
  resolveEffectiveApiKey
} from './Models';
import { readKey } from './Storage';
import { selectApiKey } from './KeyPool';
import { RegisteredTool } from './ToolRegistry';
import { ToolExecutionOutput } from './ToolLoop';
import {
  aspectRatioToPixelSize,
  defaultMediaParams,
  isModelImageCapable
} from './MediaCreationModels';
import { executeMediaGeneration } from './MediaAdapters';

export const GENERATE_IMAGE_TOOL_NAME = 'generate_image';

interface ResolvedImageTarget {
  provider: Provider;
  modelId: string;
}

export function buildGenerateImageToolDeclaration(): RegisteredTool {
  return {
    source: 'media',
    requiresApproval: false,
    declaration: {
      name: GENERATE_IMAGE_TOOL_NAME,
      description: 'Generate an image from a text prompt using the configured image generation model and return it directly in the conversation.',
      parametersJson:
        '{"type":"object","properties":{"prompt":{"type":"string","description":"Detailed visual prompt describing what image to generate."},"aspect_ratio":{"type":"string","enum":["1:1","16:9","9:16","4:3","3:4","3:2","2:3","21:9"],"description":"Optional output aspect ratio, defaults to 1:1."},"negative_prompt":{"type":"string","description":"Optional elements to avoid in the generated image."}},"required":["prompt"]}'
    }
  };
}

function resolveDefaultImageModel(workspace: Workspace): ResolvedImageTarget | undefined {
  const defaults = workspace.modelDefaults;
  if (defaults && defaults.imageProviderId && defaults.imageModelId) {
    const prov = workspace.providers.find((p: Provider): boolean =>
      p.id === defaults.imageProviderId && p.enabled !== false && isProviderConfigured(p)
    );
    if (prov) {
      return { provider: prov, modelId: defaults.imageModelId };
    }
  }
  for (let i = 0; i < workspace.providers.length; i++) {
    const p = workspace.providers[i];
    if (p.enabled === false || !isProviderConfigured(p)) continue;
    const specs: ModelSpec[] = providerEnabledModels(p);
    for (let j = 0; j < specs.length; j++) {
      if (isModelImageCapable(specs[j])) {
        return { provider: p, modelId: specs[j].id };
      }
    }
  }
  const active = workspace.providers.find((p: Provider): boolean =>
    p.id === workspace.activeProvider && p.enabled !== false && isProviderConfigured(p)
  ) || workspace.providers.find((p: Provider): boolean => p.enabled !== false && isProviderConfigured(p));
  if (!active) return undefined;
  return { provider: active, modelId: active.model || 'dall-e-3' };
}

async function readLocalBytesAsBase64(filePath: string): Promise<string> {
  const st = await fs.stat(filePath);
  if (st.size <= 0 || st.size > 16 * 1024 * 1024) return '';
  const file = await fs.open(filePath, fs.OpenMode.READ_ONLY);
  try {
    const buf = new ArrayBuffer(st.size);
    const readLen = await fs.read(file.fd, buf);
    const bytes = new Uint8Array(buf, 0, Math.max(0, readLen));
    return new util.Base64Helper().encodeToStringSync(bytes);
  } finally {
    await fs.close(file.fd);
  }
}

export async function executeGenerateImageToolCall(
  argsJson: string,
  workspace: Workspace,
  filesDir: string
): Promise<ToolExecutionOutput> {
  let prompt = '';
  let aspectRatio = '1:1';
  let negativePrompt = '';
  try {
    const parsed = JSON.parse(argsJson || '{}') as Record<string, Object>;
    if (typeof parsed['prompt'] === 'string') prompt = parsed['prompt'].trim();
    if (typeof parsed['aspect_ratio'] === 'string' && parsed['aspect_ratio'].trim()) {
      aspectRatio = parsed['aspect_ratio'].trim();
    }
    if (typeof parsed['negative_prompt'] === 'string') {
      negativePrompt = parsed['negative_prompt'].trim();
    }
  } catch (_) {
    return { text: 'generate_image 参数 JSON 无效', isError: true };
  }
  if (!prompt) {
    return { text: '请提供生图提示词 prompt', isError: true };
  }
  const target = resolveDefaultImageModel(workspace);
  if (!target) {
    return { text: '未找到可用的生图模型，请在默认模型或供应商设置中配置生图模型。', isError: true };
  }
  let secretRef = target.provider.secretRef || '';
  if (target.provider.apiKeys && target.provider.apiKeys.length > 0) {
    const picked = selectApiKey(target.provider.id, target.provider.apiKeys, target.provider.keyStrategy || 'round_robin');
    if (picked && picked.secretRef) {
      secretRef = picked.secretRef;
    }
  }
  const rawKey = secretRef ? await readKey(secretRef) : '';
  const apiKey = resolveEffectiveApiKey(target.provider, rawKey);
  const proxyPass = target.provider.proxy?.passwordRef ? await readKey(target.provider.proxy.passwordRef) : '';
  const params = defaultMediaParams('image');
  params.aspectRatio = aspectRatio;
  const px = aspectRatioToPixelSize(aspectRatio, 'image');
  params.width = px.width;
  params.height = px.height;
  params.negativePrompt = negativePrompt;

  try {
    const res = await executeMediaGeneration({
      provider: target.provider,
      apiKey,
      proxyPassword: proxyPass,
      modelId: target.modelId,
      mode: 'image',
      prompt,
      params,
      filesDir
    });
    const images: Attachment[] = [];
    for (let i = 0; i < res.outputs.length; i++) {
      const out = res.outputs[i];
      if (!out.filePath) continue;
      const b64 = await readLocalBytesAsBase64(out.filePath);
      images.push({
        name: `generated_${i + 1}.png`,
        mime: out.mime || 'image/png',
        data: b64,
        kind: 'image',
        filePath: out.filePath
      });
    }
    if (images.length === 0) {
      return { text: '模型未输出有效图片文件', isError: true };
    }
    return {
      text: `已使用 ${target.provider.name} / ${target.modelId} 生成 ${images.length} 张图片（比例 ${aspectRatio}）。`,
      images
    };
  } catch (e) {
    return {
      text: `生图失败：${(e as Error).message || String(e)}`,
      isError: true
    };
  }
}
