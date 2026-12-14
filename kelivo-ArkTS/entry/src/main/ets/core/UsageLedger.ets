import { TokenUsage } from './Models';

export type UsagePurpose =
  'chat' | 'title' | 'summary' | 'translate' | 'suggestion' | 'ocr' | 'prompt_enhance' | 'memory' | 'media' | 'tts';

export interface UsageEventRow {
  id: string;
  ts: number;
  day: string;
  conversationId: string;
  messageId: string;
  assistantId: string;
  providerId: string;
  providerName: string;
  modelId: string;
  purpose: UsagePurpose;
  requestCount: number;
  promptTokens: number;
  completionTokens: number;
  cachedTokens: number;
  cacheWriteTokens: number;
  reasoningTokens: number;
  totalTokens: number;
  durationMs: number;
  firstTokenMs: number;
  costUsd: number;
  savedUsd: number;
  isEstimatedCost: boolean;
}

export interface ModelPriceEntry {
  prefix: string;
  inputPer1M: number;      // USD per 1M uncached input tokens
  outputPer1M: number;     // USD per 1M output tokens
  cachedReadPer1M: number; // USD per 1M cached-read input tokens
  cacheWritePer1M?: number;
}

export interface CostEstimate {
  costUsd: number;
  savedUsd: number;
  isEstimatedCost: boolean;
}

export const DEFAULT_USD_TO_CNY_RATE = 7.25;

// Representative per-1M USD list prices aligned with upstream catalog estimation
const MODEL_PRICE_CATALOG: ModelPriceEntry[] = [
  { prefix: 'gpt-5-mini', inputPer1M: 0.25, outputPer1M: 2.0, cachedReadPer1M: 0.025 },
  { prefix: 'gpt-5-nano', inputPer1M: 0.05, outputPer1M: 0.4, cachedReadPer1M: 0.005 },
  { prefix: 'gpt-5', inputPer1M: 1.25, outputPer1M: 10.0, cachedReadPer1M: 0.125 },
  { prefix: 'gpt-4.1-mini', inputPer1M: 0.4, outputPer1M: 1.6, cachedReadPer1M: 0.1 },
  { prefix: 'gpt-4.1-nano', inputPer1M: 0.1, outputPer1M: 0.4, cachedReadPer1M: 0.025 },
  { prefix: 'gpt-4.1', inputPer1M: 2.0, outputPer1M: 8.0, cachedReadPer1M: 0.5 },
  { prefix: 'gpt-4o-mini', inputPer1M: 0.15, outputPer1M: 0.6, cachedReadPer1M: 0.075 },
  { prefix: 'gpt-4o', inputPer1M: 2.5, outputPer1M: 10.0, cachedReadPer1M: 1.25 },
  { prefix: 'o4-mini', inputPer1M: 1.1, outputPer1M: 4.4, cachedReadPer1M: 0.275 },
  { prefix: 'o3-mini', inputPer1M: 1.1, outputPer1M: 4.4, cachedReadPer1M: 0.55 },
  { prefix: 'o3', inputPer1M: 2.0, outputPer1M: 8.0, cachedReadPer1M: 0.5 },
  { prefix: 'claude-opus-4', inputPer1M: 15.0, outputPer1M: 75.0, cachedReadPer1M: 1.5, cacheWritePer1M: 18.75 },
  { prefix: 'claude-sonnet-4', inputPer1M: 3.0, outputPer1M: 15.0, cachedReadPer1M: 0.3, cacheWritePer1M: 3.75 },
  { prefix: 'claude-3-7-sonnet', inputPer1M: 3.0, outputPer1M: 15.0, cachedReadPer1M: 0.3, cacheWritePer1M: 3.75 },
  { prefix: 'claude-3-5-sonnet', inputPer1M: 3.0, outputPer1M: 15.0, cachedReadPer1M: 0.3, cacheWritePer1M: 3.75 },
  { prefix: 'claude-3-5-haiku', inputPer1M: 0.8, outputPer1M: 4.0, cachedReadPer1M: 0.08, cacheWritePer1M: 1.0 },
  { prefix: 'gemini-3-flash', inputPer1M: 0.3, outputPer1M: 1.5, cachedReadPer1M: 0.075 },
  { prefix: 'gemini-3', inputPer1M: 1.25, outputPer1M: 10.0, cachedReadPer1M: 0.31 },
  { prefix: 'gemini-2.5-pro', inputPer1M: 1.25, outputPer1M: 10.0, cachedReadPer1M: 0.31 },
  { prefix: 'gemini-2.5-flash', inputPer1M: 0.3, outputPer1M: 2.5, cachedReadPer1M: 0.075 },
  { prefix: 'gemini-2.0-flash', inputPer1M: 0.1, outputPer1M: 0.4, cachedReadPer1M: 0.025 },
  { prefix: 'deepseek-reasoner', inputPer1M: 0.55, outputPer1M: 2.19, cachedReadPer1M: 0.14 },
  { prefix: 'deepseek-r1', inputPer1M: 0.55, outputPer1M: 2.19, cachedReadPer1M: 0.14 },
  { prefix: 'deepseek-chat', inputPer1M: 0.27, outputPer1M: 1.1, cachedReadPer1M: 0.07 },
  { prefix: 'deepseek-v3', inputPer1M: 0.27, outputPer1M: 1.1, cachedReadPer1M: 0.07 },
  { prefix: 'grok-4', inputPer1M: 3.0, outputPer1M: 15.0, cachedReadPer1M: 0.75 },
  { prefix: 'grok-3-mini', inputPer1M: 0.3, outputPer1M: 0.5, cachedReadPer1M: 0.075 },
  { prefix: 'grok-3', inputPer1M: 3.0, outputPer1M: 15.0, cachedReadPer1M: 0.75 },
  { prefix: 'kimi-k2', inputPer1M: 0.6, outputPer1M: 2.5, cachedReadPer1M: 0.15 },
  { prefix: 'qwen3', inputPer1M: 0.28, outputPer1M: 1.1, cachedReadPer1M: 0.07 },
  { prefix: 'qwen-max', inputPer1M: 0.35, outputPer1M: 1.4, cachedReadPer1M: 0.09 },
  { prefix: 'qwen-plus', inputPer1M: 0.12, outputPer1M: 0.4, cachedReadPer1M: 0.03 },
  { prefix: 'glm-4.5', inputPer1M: 0.3, outputPer1M: 1.2, cachedReadPer1M: 0.08 },
  { prefix: 'glm-4', inputPer1M: 0.2, outputPer1M: 0.8, cachedReadPer1M: 0.05 },
  { prefix: 'doubao-seed', inputPer1M: 0.15, outputPer1M: 0.6, cachedReadPer1M: 0.04 },
  { prefix: 'minimax', inputPer1M: 0.3, outputPer1M: 1.2, cachedReadPer1M: 0.08 }
];

function normalizeModelLookupName(modelId: string): string {
  const raw = (modelId || '').trim().toLowerCase();
  const slash = raw.lastIndexOf('/');
  return slash >= 0 ? raw.slice(slash + 1) : raw;
}

export function lookupModelPrice(modelId: string): ModelPriceEntry | undefined {
  const norm = normalizeModelLookupName(modelId);
  if (!norm) return undefined;
  for (let i = 0; i < MODEL_PRICE_CATALOG.length; i++) {
    const entry = MODEL_PRICE_CATALOG[i];
    if (norm === entry.prefix || norm.startsWith(entry.prefix) || norm.includes(entry.prefix)) {
      return entry;
    }
  }
  return undefined;
}

/** Estimate token cost in USD and cache-hit savings, honoring optional provider multiplier (priceRate). */
export function estimateUsageCost(
  modelId: string,
  usage: TokenUsage,
  providerPriceRate?: number
): CostEstimate {
  const rate = (typeof providerPriceRate === 'number' && providerPriceRate > 0) ? providerPriceRate : 1.0;
  const price = lookupModelPrice(modelId);
  if (!price) {
    return { costUsd: 0, savedUsd: 0, isEstimatedCost: false };
  }
  const prompt = Math.max(0, usage.promptTokens || 0);
  const cached = Math.min(prompt, Math.max(0, usage.cachedTokens || 0));
  const cacheWrite = Math.max(0, usage.cacheWriteTokens || 0);
  const uncachedPrompt = Math.max(0, prompt - cached);
  const completion = Math.max(0, usage.completionTokens || 0);

  const inputCost = (uncachedPrompt / 1000000) * price.inputPer1M;
  const cacheReadCost = (cached / 1000000) * price.cachedReadPer1M;
  const cacheWriteRate = price.cacheWritePer1M !== undefined ? price.cacheWritePer1M : price.inputPer1M;
  const cacheWriteCost = (cacheWrite / 1000000) * cacheWriteRate;
  const outputCost = (completion / 1000000) * price.outputPer1M;

  const fullPromptWithoutCacheCost = (prompt / 1000000) * price.inputPer1M;
  const actualPromptReadCost = inputCost + cacheReadCost;
  const savedUsd = Math.max(0, (fullPromptWithoutCacheCost - actualPromptReadCost) * rate);
  const costUsd = Math.max(0, (actualPromptReadCost + cacheWriteCost + outputCost) * rate);

  return {
    costUsd,
    savedUsd,
    isEstimatedCost: true
  };
}

export function convertUsdToCurrency(
  usd: number,
  currency: 'USD' | 'CNY',
  rate: number = DEFAULT_USD_TO_CNY_RATE
): number {
  const safe = usd > 0 ? usd : 0;
  return currency === 'USD' ? safe : safe * (rate > 0 ? rate : DEFAULT_USD_TO_CNY_RATE);
}

export function formatCurrencyAmount(usd: number, currency: 'USD' | 'CNY'): string {
  const sym = currency === 'USD' ? '$' : '¥';
  const val = convertUsdToCurrency(usd, currency);
  if (val <= 0) return sym + '0.00';
  if (val < 0.001) return sym + val.toFixed(5);
  if (val < 0.1) return sym + val.toFixed(4);
  if (val < 10) return sym + val.toFixed(3);
  return sym + val.toFixed(2);
}

export function usagePurposeLabel(purpose: UsagePurpose): string {
  if (purpose === 'chat') return '对话';
  if (purpose === 'title') return '标题';
  if (purpose === 'summary') return '摘要';
  if (purpose === 'translate') return '翻译';
  if (purpose === 'suggestion') return '追问建议';
  if (purpose === 'ocr') return 'OCR';
  if (purpose === 'prompt_enhance') return '提示词润色';
  if (purpose === 'memory') return '记忆整理';
  if (purpose === 'media') return '媒体创作';
  if (purpose === 'tts') return '语音合成';
  return '其他';
}
