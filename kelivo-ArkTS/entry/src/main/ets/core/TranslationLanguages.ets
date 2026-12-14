export interface TranslationLanguageOption {
  id: string;
  name: string;
  flag: string;
  promptName: string;
  isCustom?: boolean;
}

export interface TranslationPreferences {
  hiddenBuiltinIds: string[];
  customLanguages: TranslationLanguageOption[];
  sourceLangId?: string;
  targetLangId?: string;
  chatTargetLangId?: string;
}

export const AUTO_DETECT_TRANSLATION_LANGUAGE: TranslationLanguageOption = {
  id: 'auto',
  name: '自动检测',
  flag: '🌐',
  promptName: 'auto'
};

export const BUILTIN_TRANSLATION_LANGUAGES: TranslationLanguageOption[] = [
  { id: 'zh-CN', name: '简体中文', flag: '🇨🇳', promptName: 'Simplified Chinese' },
  { id: 'zh-TW', name: '繁體中文', flag: '🇭🇰', promptName: 'Traditional Chinese' },
  { id: 'en', name: 'English', flag: '🇺🇸', promptName: 'English' },
  { id: 'ja', name: '日本語', flag: '🇯🇵', promptName: 'Japanese' },
  { id: 'ko', name: '한국어', flag: '🇰🇷', promptName: 'Korean' },
  { id: 'fr', name: 'Français', flag: '🇫🇷', promptName: 'French' },
  { id: 'de', name: 'Deutsch', flag: '🇩🇪', promptName: 'German' },
  { id: 'es', name: 'Español', flag: '🇪🇸', promptName: 'Spanish' },
  { id: 'ru', name: 'Русский', flag: '🇷🇺', promptName: 'Russian' },
  { id: 'pt', name: 'Português', flag: '🇵🇹', promptName: 'Portuguese' },
  { id: 'it', name: 'Italiano', flag: '🇮🇹', promptName: 'Italian' },
  { id: 'ar', name: 'العربية', flag: '🇸🇦', promptName: 'Arabic' },
  { id: 'tr', name: 'Türkçe', flag: '🇹🇷', promptName: 'Turkish' }
];

function decodeUtf16CodePoints(raw: string): number[] {
  const cps: number[] = [];
  for (let i = 0; i < raw.length; i++) {
    const code = raw.charCodeAt(i);
    if (code >= 0xd800 && code <= 0xdbff && i + 1 < raw.length) {
      const next = raw.charCodeAt(i + 1);
      if (next >= 0xdc00 && next <= 0xdfff) {
        cps.push(0x10000 + ((code - 0xd800) << 10) + (next - 0xdc00));
        i++;
        continue;
      }
    }
    cps.push(code);
  }
  return cps;
}

function isRegionalIndicator(cp: number): boolean {
  return cp >= 0x1f1e6 && cp <= 0x1f1ff;
}

function isFlagEmojiBaseCodePoint(cp: number): boolean {
  if (isRegionalIndicator(cp)) return true;
  if (cp >= 0x1f300 && cp <= 0x1faff) return true;
  if (cp >= 0x2600 && cp <= 0x27bf) return true;
  if (cp >= 0xe0061 && cp <= 0xe007f) return true; // subdivision tag chars (e.g. Scotland/England)
  return false;
}

function isEmojiModifierOrJoiner(cp: number): boolean {
  return cp === 0x200d || cp === 0xfe0f || cp === 0xfe0e || (cp >= 0x1f3fb && cp <= 0x1f3ff);
}

/** Validate that a custom language flag is empty (fallback '🏳️') or a single emoji grapheme. */
export function isValidCustomFlagEmoji(flag: string): boolean {
  const clean = flag.trim();
  if (clean.length === 0) return true;
  if (/[\sA-Za-z0-9]/.test(clean)) return false;
  const cps = decodeUtf16CodePoints(clean);
  if (cps.length === 0) return true;

  // Case 1: Pair of regional indicators (e.g. 🇨🇳, 🇯🇵, 🇺🇸)
  if (isRegionalIndicator(cps[0])) {
    return cps.length === 2 && isRegionalIndicator(cps[1]);
  }

  // Case 2: Subdivision flag sequence starting with Black Flag 🏴 (0x1F3F4)
  if (cps[0] === 0x1f3f4 && cps.length >= 2 && cps[cps.length - 1] === 0xe007f) {
    for (let i = 1; i < cps.length; i++) {
      if (cps[i] < 0xe0020 || cps[i] > 0xe007f) return false;
    }
    return true;
  }

  // Case 3: Single base emoji (+ optional ZWJ-joined emoji modifiers/VS16, max 8 code points)
  if (!isFlagEmojiBaseCodePoint(cps[0]) || cps.length > 8) return false;
  let expectingJoinedBase = false;
  for (let i = 1; i < cps.length; i++) {
    const cp = cps[i];
    if (expectingJoinedBase) {
      if (!isFlagEmojiBaseCodePoint(cp)) return false;
      expectingJoinedBase = false;
      continue;
    }
    if (cp === 0x200d) {
      expectingJoinedBase = true;
      continue;
    }
    if (!isEmojiModifierOrJoiner(cp)) {
      return false;
    }
  }
  return !expectingJoinedBase;
}

/** Build a validated custom translation language option. */
export function createCustomTranslationLanguage(
  name: string,
  flag: string,
  existingId?: string
): TranslationLanguageOption {
  const cleanName = name.trim();
  if (cleanName.length === 0) {
    throw new Error('语言名称不能为空');
  }
  const cleanFlag = flag.trim();
  if (!isValidCustomFlagEmoji(cleanFlag)) {
    throw new Error('图标仅支持留空或单个国旗/Emoji');
  }
  const id = existingId && existingId.trim().length > 0
    ? existingId.trim()
    : `custom_${Date.now().toString(36)}_${Math.random().toString(36).slice(2, 6)}`;
  return {
    id,
    name: cleanName,
    flag: cleanFlag.length > 0 ? cleanFlag : '🏳️',
    promptName: cleanName,
    isCustom: true
  };
}

export function defaultTranslationPreferences(): TranslationPreferences {
  return {
    hiddenBuiltinIds: [],
    customLanguages: [],
    sourceLangId: 'auto',
    targetLangId: 'zh-CN',
    chatTargetLangId: 'auto'
  };
}

export function cloneTranslationLanguage(opt: TranslationLanguageOption): TranslationLanguageOption {
  return {
    id: opt.id,
    name: opt.name,
    flag: opt.flag,
    promptName: opt.promptName,
    isCustom: opt.isCustom
  };
}

/** Normalize translation preferences and guarantee at least one visible target language. */
export function normalizeTranslationPreferences(raw?: TranslationPreferences): TranslationPreferences {
  const builtinIds = new Set<string>(BUILTIN_TRANSLATION_LANGUAGES.map((b: TranslationLanguageOption): string => b.id));
  const customList: TranslationLanguageOption[] = [];
  const seenCustom = new Set<string>();
  if (raw && Array.isArray(raw.customLanguages)) {
    for (let i = 0; i < raw.customLanguages.length; i++) {
      const c = raw.customLanguages[i];
      if (!c || typeof c.name !== 'string') continue;
      const cleanName = c.name.trim();
      if (cleanName.length === 0) continue;
      const cid = (c.id && c.id.trim().length > 0) ? c.id.trim() : `custom_${i}_${cleanName}`;
      if (seenCustom.has(cid) || builtinIds.has(cid)) continue;
      seenCustom.add(cid);
      const cFlag = typeof c.flag === 'string' && isValidCustomFlagEmoji(c.flag) && c.flag.trim().length > 0
        ? c.flag.trim()
        : '🏳️';
      customList.push({
        id: cid,
        name: cleanName,
        flag: cFlag,
        promptName: (c.promptName && c.promptName.trim().length > 0) ? c.promptName.trim() : cleanName,
        isCustom: true
      });
    }
  }

  let hidden: string[] = [];
  if (raw && Array.isArray(raw.hiddenBuiltinIds)) {
    const hSet = new Set<string>();
    for (let i = 0; i < raw.hiddenBuiltinIds.length; i++) {
      const id = raw.hiddenBuiltinIds[i];
      if (builtinIds.has(id) && !hSet.has(id)) {
        hSet.add(id);
        hidden.push(id);
      }
    }
  }

  // Ensure at least one visible target language exists across built-in + custom languages
  const visibleBuiltinCount = BUILTIN_TRANSLATION_LANGUAGES.filter((b: TranslationLanguageOption): boolean =>
    hidden.indexOf(b.id) < 0
  ).length;
  if (visibleBuiltinCount + customList.length === 0) {
    hidden = hidden.filter((id: string): boolean => id !== 'zh-CN');
  }

  const normalized: TranslationPreferences = {
    hiddenBuiltinIds: hidden,
    customLanguages: customList,
    sourceLangId: raw?.sourceLangId || 'auto',
    targetLangId: raw?.targetLangId || 'zh-CN',
    chatTargetLangId: raw?.chatTargetLangId || 'auto'
  };

  const visible = resolveVisibleTargetLanguages(normalized);
  if (!visible.some((item: TranslationLanguageOption): boolean => item.id === normalized.targetLangId)) {
    normalized.targetLangId = visible[0].id;
  }
  if (normalized.sourceLangId !== 'auto'
    && !visible.some((item: TranslationLanguageOption): boolean => item.id === normalized.sourceLangId)) {
    normalized.sourceLangId = 'auto';
  }
  if (normalized.chatTargetLangId !== 'auto'
    && !visible.some((item: TranslationLanguageOption): boolean => item.id === normalized.chatTargetLangId)) {
    normalized.chatTargetLangId = 'auto';
  }
  return normalized;
}

/** Return visible target languages (built-ins not hidden followed by user custom languages). */
export function resolveVisibleTargetLanguages(prefs?: TranslationPreferences): TranslationLanguageOption[] {
  const hidden = new Set<string>(prefs?.hiddenBuiltinIds || []);
  const result: TranslationLanguageOption[] = [];
  for (let i = 0; i < BUILTIN_TRANSLATION_LANGUAGES.length; i++) {
    const item = BUILTIN_TRANSLATION_LANGUAGES[i];
    if (!hidden.has(item.id)) {
      result.push(cloneTranslationLanguage(item));
    }
  }
  const customs = prefs?.customLanguages || [];
  for (let i = 0; i < customs.length; i++) {
    if (customs[i].name.trim().length > 0) {
      result.push(cloneTranslationLanguage(customs[i]));
    }
  }
  if (result.length === 0) {
    result.push(cloneTranslationLanguage(BUILTIN_TRANSLATION_LANGUAGES[0]));
  }
  return result;
}

/** Return all built-in + custom languages for the target language manager UI. */
export function resolveAllManageableLanguages(prefs?: TranslationPreferences): TranslationLanguageOption[] {
  const result: TranslationLanguageOption[] = [];
  for (let i = 0; i < BUILTIN_TRANSLATION_LANGUAGES.length; i++) {
    result.push(cloneTranslationLanguage(BUILTIN_TRANSLATION_LANGUAGES[i]));
  }
  const customs = prefs?.customLanguages || [];
  for (let i = 0; i < customs.length; i++) {
    result.push(cloneTranslationLanguage(customs[i]));
  }
  return result;
}

/** Find a translation language option by id (including 'auto'). */
export function findTranslationLanguage(
  id: string | undefined,
  prefs?: TranslationPreferences
): TranslationLanguageOption | undefined {
  if (!id || id === 'auto') return AUTO_DETECT_TRANSLATION_LANGUAGE;
  const visible = resolveAllManageableLanguages(prefs);
  return visible.find((item: TranslationLanguageOption): boolean => item.id === id);
}

/** Resolve standalone translate panel target language. */
export function resolveStandaloneTargetLanguage(prefs?: TranslationPreferences): TranslationLanguageOption {
  const visible = resolveVisibleTargetLanguages(prefs);
  const found = visible.find((item: TranslationLanguageOption): boolean => item.id === prefs?.targetLangId);
  return found ?? visible[0];
}

/** Resolve standalone translate panel source language (or auto-detect). */
export function resolveStandaloneSourceLanguage(prefs?: TranslationPreferences): TranslationLanguageOption {
  const sid = prefs?.sourceLangId;
  if (!sid || sid === 'auto') return AUTO_DETECT_TRANSLATION_LANGUAGE;
  const visible = resolveVisibleTargetLanguages(prefs);
  return visible.find((item: TranslationLanguageOption): boolean => item.id === sid) ?? AUTO_DETECT_TRANSLATION_LANGUAGE;
}

/** Build the system prompt for standalone translation. */
export function buildTranslationSystemPrompt(
  source: TranslationLanguageOption,
  target: TranslationLanguageOption,
  tone: string
): string {
  const srcDesc = source.id === 'auto' ? '自动检测源语言' : `源语言「${source.name} (${source.promptName})」`;
  return `你是专业多语言翻译专家。请将用户输入从${srcDesc}精准翻译为目标语言「${target.name} (${target.promptName})」，语气风格要求「${tone}」。保留原有的 Markdown 格式、代码块、数字和专有名词；只输出译文正文，不要添加多余解释。`;
}
