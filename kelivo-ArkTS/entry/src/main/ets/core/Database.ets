import { relationalStore } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import {
  Attachment,
  ChatMessage,
  ContextLogEntry,
  Conversation,
  MessageVersion,
  Provider,
  RequestLogEntry,
  TokenUsage,
  UsageStatRow,
  Workspace,
  attachmentRequiresOffload,
  defaultAppearance,
  defaultGenerationParams,
  defaultInstructionCards,
  defaultMediaTopics,
  defaultQuickPhrases,
  defaultSearchServices,
  defaultSystemSettings,
  initialWorkspace,
  isPdfBinaryAttachment,
  mumuApiPreset,
  normalizeBackupConfig,
  normalizeInstructionCards,
  normalizeProxyConfig,
  normalizeQuickPhrases,
  normalizeTranslationPreferences,
  normalizeWorldBooks,
  seanAiPreset,
  xinyunPreset
} from './Models';
import { saveAttachmentToSandbox } from './AttachmentStore';
import { sanitizeAttachmentId } from './WorkspaceDiff';
import {
  UsageEventRow,
  UsagePurpose,
  estimateUsageCost
} from './UsageLedger';
import { MediaBatchRecord } from './MediaCreationModels';
import {
  normalizeMemoryEntries,
  normalizeMemorySettings,
  normalizeUserProfileFields
} from './MemoryLogic';

export type ConversationSearchScope = 'all' | 'title' | 'user' | 'assistant';

export interface ConversationSearchHit {
  convId: string;
  convTitle: string;
  msgId: string;
  msgIndex: number;
  role: 'title' | 'user' | 'assistant';
  snippetBefore: string;
  snippetMatch: string;
  snippetAfter: string;
  updated: number;
}

interface ConversationMetaPayload {
  ephemeral?: boolean;
  contextStartIndex?: number;
  memoryOrganizedThrough?: string;
  overrideProviderId?: string;
  overrideModel?: string;
  overridePrompt?: string;
  enabledMcpIds?: string[];
  enabledSkillIds?: string[];
  workspaceId?: string;
  toolPermissionMode?: 'ask' | 'full';
  draftText?: string;
  imageGenMode?: boolean;
  suggestions?: string[];
}

function hydrateWorkspaceDefaults(ws: Workspace): Workspace {
  const base = initialWorkspace();
  if (!ws.providers || !ws.providers.length) ws.providers = base.providers;
  if (!ws.personas || !ws.personas.length) ws.personas = base.personas;
  if (!ws.conversations) ws.conversations = [];
  if (!ws.searchServices || !ws.searchServices.length) ws.searchServices = defaultSearchServices();
  if (!ws.activeSearchId) ws.activeSearchId = ws.searchServices[0].id;
  if (!ws.mcpServers) ws.mcpServers = [];
  if (!ws.generationParams) ws.generationParams = defaultGenerationParams();
  if (!ws.modelDefaults) ws.modelDefaults = base.modelDefaults;
  if (!ws.tts) ws.tts = base.tts;
  if (!ws.asr) ws.asr = base.asr;
  ws.memories = normalizeMemoryEntries(ws.memories);
  ws.userProfile = normalizeUserProfileFields(ws.userProfile);
  if (!ws.memoryTraces) ws.memoryTraces = [];
  ws.memorySettings = normalizeMemorySettings(ws.memorySettings);
  ws.globalProxy = normalizeProxyConfig(ws.globalProxy, true);
  ws.worldBooks = normalizeWorldBooks(ws.worldBooks);
  const normalizedCards = normalizeInstructionCards(ws.instructionCards);
  ws.instructionCards = normalizedCards.length > 0 ? normalizedCards : defaultInstructionCards();
  if (!ws.activeInstructionIds) ws.activeInstructionIds = [];
  const normalizedPhrases = normalizeQuickPhrases(ws.quickPhrases);
  ws.quickPhrases = normalizedPhrases.length > 0 ? normalizedPhrases : defaultQuickPhrases();
  if (!ws.skills) ws.skills = [];
  if (!ws.workspaces) ws.workspaces = [];
  if (!ws.envVars) ws.envVars = [];
  if (!ws.scheduledTasks) ws.scheduledTasks = [];
  if (!ws.browserBookmarks) ws.browserBookmarks = base.browserBookmarks;
  if (!ws.appearance) ws.appearance = defaultAppearance();
  if (!ws.systemSettings) ws.systemSettings = defaultSystemSettings();
  ws.translationPrefs = normalizeTranslationPreferences(ws.translationPrefs);
  if (!ws.systemSettings.seededPresetsV138) {
    const insertAfterId = (targetId: string, newPreset: Provider): void => {
      if (ws.providers.some((p: Provider): boolean => p.id === newPreset.id || p.name === newPreset.name)) {
        return;
      }
      const idx = ws.providers.findIndex((p: Provider): boolean => p.id === targetId);
      if (idx >= 0) {
        ws.providers.splice(idx + 1, 0, newPreset);
      } else {
        ws.providers.push(newPreset);
      }
    };
    insertAfterId('openrouter', seanAiPreset());
    insertAfterId('zhipu', mumuApiPreset());
    insertAfterId('mumu-api', xinyunPreset());
    ws.systemSettings.seededPresetsV138 = true;
  }
  if (!ws.mediaTopics || ws.mediaTopics.length === 0) {
    ws.mediaTopics = defaultMediaTopics();
  }
  if (ws.systemSettings.enableImageGenTool === undefined) {
    ws.systemSettings.enableImageGenTool = true;
  }
  if (!ws.toolOverrides) ws.toolOverrides = [];
  if (!ws.snapshots) ws.snapshots = [];
  if (!ws.backupConfig) {
    ws.backupConfig = normalizeBackupConfig();
    if (ws.systemSettings && ws.systemSettings.autoSnapshotEnabled === false) {
      ws.backupConfig.localCopiesEnabled = false;
    }
  } else {
    ws.backupConfig = normalizeBackupConfig(ws.backupConfig);
  }
  if (ws.search && !ws.searchServices.some((s) => s.kind === ws.search?.kind && s.endpoint === ws.search?.endpoint)) {
    const legacy = ws.search;
    ws.searchServices.push({
      id: 'search-legacy',
      kind: legacy.kind,
      name: legacy.kind === 'tavily' ? 'Tavily (迁移)' : 'SearXNG (迁移)',
      endpoint: legacy.endpoint,
      apiKeys: legacy.secretRef ? [{
        id: 'key-legacy',
        label: '迁移密钥',
        secretRef: legacy.secretRef,
        priority: 0,
        usageCount: 0,
        errorCount: 0,
        disabledUntil: 0
      }] : [],
      keyStrategy: 'round_robin',
      maxResults: 5,
      enabled: true,
      mode: 'pre_search',
      webFetchEnabled: true
    });
  }
  return ws;
}

export class KelivoDatabase {
  private store?: relationalStore.RdbStore;
  private openPromise?: Promise<void>;
  private context: common.UIAbilityContext;
  private queue: Promise<void> = Promise.resolve();
  private savedConvMetaSig: Map<string, string> = new Map<string, string>();
  private savedConvMsgsSig: Map<string, string> = new Map<string, string>();
  private hasSyncedChats: boolean = false;
  private searchFtsReady: boolean = false;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  private enqueue<T>(fn: () => Promise<T>): Promise<T> {
    const task = this.queue.then(fn);
    this.queue = task.then(() => {}, () => {});
    return task;
  }

  async open(): Promise<void> {
    if (this.store) return;
    if (this.openPromise) {
      await this.openPromise;
      return;
    }
    const init = (async (): Promise<void> => {
      const config: relationalStore.StoreConfig = {
        name: 'kelivo.db',
        securityLevel: relationalStore.SecurityLevel.S1
      };
      const rdb = await relationalStore.getRdbStore(this.context, config);
      await rdb.executeSql('CREATE TABLE IF NOT EXISTS kv_meta (k TEXT PRIMARY KEY, v TEXT NOT NULL)');
      await rdb.executeSql('CREATE TABLE IF NOT EXISTS conversations (id TEXT PRIMARY KEY, title TEXT, updated INTEGER, pinned INTEGER, persona_id TEXT, meta_json TEXT)');
      await rdb.executeSql('CREATE TABLE IF NOT EXISTS messages (id TEXT PRIMARY KEY, conversation_id TEXT, seq INTEGER, role TEXT, text TEXT, model TEXT, payload_json TEXT, created_at INTEGER)');
      await rdb.executeSql('CREATE INDEX IF NOT EXISTS idx_messages_conv ON messages (conversation_id, seq)');
      await rdb.executeSql('CREATE TABLE IF NOT EXISTS request_logs (id TEXT PRIMARY KEY, ts INTEGER, provider TEXT, model TEXT, url TEXT, status INTEGER, duration_ms INTEGER, req_preview TEXT, resp_preview TEXT, error TEXT)');
      await rdb.executeSql('CREATE TABLE IF NOT EXISTS context_logs (id TEXT PRIMARY KEY, ts INTEGER, conversation_id TEXT, model TEXT, payload_json TEXT, token_estimate INTEGER)');
      await rdb.executeSql('CREATE TABLE IF NOT EXISTS usage_stats (id TEXT PRIMARY KEY, day TEXT, model TEXT, persona_id TEXT, prompt_tokens INTEGER, completion_tokens INTEGER, cached_tokens INTEGER, msg_count INTEGER)');
      await rdb.executeSql(
        'CREATE TABLE IF NOT EXISTS usage_events (' +
        'id TEXT PRIMARY KEY, ts INTEGER, day TEXT, conversation_id TEXT, message_id TEXT, assistant_id TEXT, ' +
        'provider_id TEXT, provider_name TEXT, model_id TEXT, purpose TEXT, request_count INTEGER, ' +
        'prompt_tokens INTEGER, completion_tokens INTEGER, cached_tokens INTEGER, cache_write_tokens INTEGER, ' +
        'reasoning_tokens INTEGER, total_tokens INTEGER, duration_ms INTEGER, first_token_ms INTEGER, ' +
        'cost_usd REAL, saved_usd REAL, is_estimated_cost INTEGER)'
      );
      await rdb.executeSql('CREATE INDEX IF NOT EXISTS idx_usage_events_ts ON usage_events (ts DESC)');
      await rdb.executeSql('CREATE INDEX IF NOT EXISTS idx_usage_events_day ON usage_events (day)');
      await rdb.executeSql(
        'CREATE TABLE IF NOT EXISTS message_search_idx (' +
        'msg_id TEXT PRIMARY KEY, conv_id TEXT, seq INTEGER, role TEXT, conv_title TEXT, content TEXT, updated INTEGER)'
      );
      await rdb.executeSql('CREATE INDEX IF NOT EXISTS idx_search_conv ON message_search_idx (conv_id)');
      await rdb.executeSql(
        'CREATE TABLE IF NOT EXISTS media_batches (' +
        'id TEXT PRIMARY KEY, topic_id TEXT, mode TEXT, status TEXT, created_at INTEGER, updated_at INTEGER, payload_json TEXT)'
      );
      await rdb.executeSql('CREATE INDEX IF NOT EXISTS idx_media_batches_topic ON media_batches (topic_id, created_at DESC)');
      try {
        await rdb.executeSql(
          'CREATE VIRTUAL TABLE IF NOT EXISTS message_search_fts USING fts4(msg_id, conv_id, seq, role, conv_title, content)'
        );
        this.searchFtsReady = true;
      } catch (_) {
        this.searchFtsReady = false;
      }
      this.store = rdb;
    })();
    this.openPromise = init;
    try {
      await init;
    } catch (e) {
      this.openPromise = undefined;
      throw e as Error;
    }
  }

  private async getMeta(key: string): Promise<string> {
    await this.open();
    const rs = await this.store!.querySql('SELECT v FROM kv_meta WHERE k = ?', [key]);
    try {
      if (rs.goToNextRow()) {
        return rs.getString(0);
      }
      return '';
    } finally {
      rs.close();
    }
  }

  private async putMeta(key: string, val: string): Promise<void> {
    await this.store!.executeSql('INSERT OR REPLACE INTO kv_meta (k, v) VALUES (?, ?)', [key, val]);
  }

  private async offloadAttachment(att: Attachment): Promise<Attachment> {
    if (!att.data) return att;
    if (isPdfBinaryAttachment(att)) {
      if (att.textFilePath) {
        let textExists = false;
        try { textExists = await fs.access(att.textFilePath); } catch (_) {}
        if (textExists) {
          att.data = '';
          return att;
        }
        att.textFilePath = undefined;
      }
      if (att.data.length < 32 * 1024) {
        return att;
      }
      try {
        const id = sanitizeAttachmentId(att.id || '', (): string => util.generateRandomUUID(true));
        const textBytes = util.TextEncoder.create().encodeInto(att.data);
        const savedTextPath = await saveAttachmentToSandbox(
          this.context.filesDir,
          id + '_text',
          att.name + '.txt',
          'text/plain',
          textBytes,
          'text'
        );
        att.id = id;
        att.textFilePath = savedTextPath;
        att.data = '';
        return {
          id,
          name: att.name,
          mime: att.mime,
          data: '',
          filePath: att.filePath,
          textFilePath: savedTextPath,
          sizeBytes: att.sizeBytes,
          kind: att.kind || 'pdf'
        };
      } catch (_) {
        return att;
      }
    }
    if (att.filePath) {
      let fileExists = false;
      try { fileExists = await fs.access(att.filePath); } catch (_) {}
      if (fileExists) {
        att.data = '';
        return att;
      }
      att.filePath = undefined;
    }
    const isBinary = att.mime.startsWith('image/') || att.mime.startsWith('audio/');
    if (!isBinary && att.data.length < 32 * 1024) return att;
    try {
      const id = sanitizeAttachmentId(att.id || '', (): string => util.generateRandomUUID(true));
      const bytes = isBinary ? new util.Base64Helper().decodeSync(att.data) : util.TextEncoder.create().encodeInto(att.data);
      const kind = att.kind || (att.mime.startsWith('image/') ? 'image' : att.mime.startsWith('audio/') ? 'audio' : 'text');
      const savedPath = await saveAttachmentToSandbox(this.context.filesDir, id, att.name, att.mime, bytes, kind);
      // Release large in-memory base64/text payload once persisted on disk
      att.id = id;
      att.filePath = savedPath;
      att.sizeBytes = bytes.length;
      att.kind = kind;
      att.data = '';
      return {
        id,
        name: att.name,
        mime: att.mime,
        data: '',
        filePath: savedPath,
        sizeBytes: bytes.length,
        kind
      };
    } catch (_) {
      return att;
    }
  }

  private attachmentNeedsOffload(att?: Attachment): boolean {
    return attachmentRequiresOffload(att);
  }

  private messageHasOffloadableMedia(m: ChatMessage): boolean {
    if (this.attachmentNeedsOffload(m.attachment)) return true;
    if (m.attachments) {
      for (let i = 0; i < m.attachments.length; i++) {
        if (this.attachmentNeedsOffload(m.attachments[i])) return true;
      }
    }
    if (m.generatedImages) {
      for (let i = 0; i < m.generatedImages.length; i++) {
        if (this.attachmentNeedsOffload(m.generatedImages[i])) return true;
      }
    }
    if (m.versions) {
      for (let vi = 0; vi < m.versions.length; vi++) {
        const genImgs = m.versions[vi].generatedImages;
        if (genImgs) {
          for (let i = 0; i < genImgs.length; i++) {
            if (this.attachmentNeedsOffload(genImgs[i])) return true;
          }
        }
      }
    }
    return false;
  }

  private buildConversationMetaJson(chat: Conversation): string {
    const meta: ConversationMetaPayload = {
      ephemeral: chat.ephemeral,
      contextStartIndex: chat.contextStartIndex,
      memoryOrganizedThrough: chat.memoryOrganizedThrough,
      overrideProviderId: chat.overrideProviderId,
      overrideModel: chat.overrideModel,
      overridePrompt: chat.overridePrompt,
      enabledMcpIds: chat.enabledMcpIds,
      enabledSkillIds: chat.enabledSkillIds,
      workspaceId: chat.workspaceId,
      toolPermissionMode: chat.toolPermissionMode,
      draftText: chat.draftText,
      imageGenMode: chat.imageGenMode,
      suggestions: chat.suggestions
    };
    return JSON.stringify(meta);
  }

  private conversationMetaSignature(chat: Conversation, metaJson: string): string {
    return `${chat.title}\u0000${chat.updated}\u0000${chat.pinned ? 1 : 0}\u0000${chat.personaId}\u0000${metaJson}`;
  }

  private async offloadConversationAttachments(chat: Conversation): Promise<Conversation> {
    let dirty = false;
    for (let i = 0; i < chat.messages.length; i++) {
      if (this.messageHasOffloadableMedia(chat.messages[i])) {
        dirty = true;
        break;
      }
    }
    if (!dirty) return chat;
    const messages: ChatMessage[] = [];
    for (let i = 0; i < chat.messages.length; i++) {
      const msg = chat.messages[i];
      const nextAtt = msg.attachment ? await this.offloadAttachment(msg.attachment) : undefined;
      let nextList: Attachment[] | undefined = undefined;
      if (msg.attachments && msg.attachments.length > 0) {
        nextList = [];
        for (let j = 0; j < msg.attachments.length; j++) {
          nextList.push(await this.offloadAttachment(msg.attachments[j]));
        }
      }
      let nextGenImgs: Attachment[] | undefined = msg.generatedImages;
      if (msg.generatedImages && msg.generatedImages.length > 0) {
        nextGenImgs = [];
        for (let j = 0; j < msg.generatedImages.length; j++) {
          nextGenImgs.push(await this.offloadAttachment(msg.generatedImages[j]));
        }
      }
      let nextVersions: MessageVersion[] | undefined = msg.versions;
      if (msg.versions && msg.versions.length > 0) {
        nextVersions = [];
        for (let vi = 0; vi < msg.versions.length; vi++) {
          const ver = msg.versions[vi];
          let nextVerGen = ver.generatedImages;
          if (ver.generatedImages && ver.generatedImages.length > 0) {
            nextVerGen = [];
            for (let j = 0; j < ver.generatedImages.length; j++) {
              nextVerGen.push(await this.offloadAttachment(ver.generatedImages[j]));
            }
          }
          nextVersions.push({
            id: ver.id,
            text: ver.text,
            reasoning: ver.reasoning,
            reasoningSignature: ver.reasoningSignature,
            model: ver.model,
            createdAt: ver.createdAt,
            usage: ver.usage,
            finishUsage: ver.finishUsage,
            requestCount: ver.requestCount,
            firstResponseMs: ver.firstResponseMs,
            firstTokenMs: ver.firstTokenMs,
            providerId: ver.providerId,
            reasoningDurationMs: ver.reasoningDurationMs,
            toolCalls: ver.toolCalls,
            generatedImages: nextVerGen,
            sources: ver.sources,
            translation: ver.translation
          });
        }
      }
      messages.push({
        id: msg.id,
        role: msg.role,
        text: msg.text,
        model: msg.model,
        attachment: nextAtt,
        attachments: nextList,
        reasoning: msg.reasoning,
        reasoningSignature: msg.reasoningSignature,
        sources: msg.sources,
        createdAt: msg.createdAt,
        usage: msg.usage,
        finishUsage: msg.finishUsage,
        requestCount: msg.requestCount,
        firstResponseMs: msg.firstResponseMs,
        firstTokenMs: msg.firstTokenMs,
        providerId: msg.providerId,
        reasoningDurationMs: msg.reasoningDurationMs,
        toolCalls: msg.toolCalls,
        generatedImages: nextGenImgs,
        quote: msg.quote,
        translation: msg.translation,
        versions: nextVersions,
        activeVersion: msg.activeVersion,
        isSummary: msg.isSummary,
        compressedCount: msg.compressedCount,
        compressionSnapshot: msg.compressionSnapshot
      });
    }
    return {
      id: chat.id,
      title: chat.title,
      updated: chat.updated,
      pinned: chat.pinned,
      messages,
      personaId: chat.personaId,
      ephemeral: chat.ephemeral,
      contextStartIndex: chat.contextStartIndex,
      memoryOrganizedThrough: chat.memoryOrganizedThrough,
      overrideProviderId: chat.overrideProviderId,
      overrideModel: chat.overrideModel,
      overridePrompt: chat.overridePrompt,
      enabledMcpIds: chat.enabledMcpIds,
      enabledSkillIds: chat.enabledSkillIds,
      workspaceId: chat.workspaceId,
      toolPermissionMode: chat.toolPermissionMode,
      draftText: chat.draftText,
      imageGenMode: chat.imageGenMode,
      suggestions: chat.suggestions
    };
  }

  async loadWorkspace(): Promise<Workspace> {
    await this.open();
    const metaRaw = await this.getMeta('workspace_meta');
    if (!metaRaw) {
      const legacyFile = this.context.filesDir + '/workspace-v1.json';
      try {
        const exists = await fs.access(legacyFile);
        if (exists) {
          const text = await fs.readText(legacyFile);
          const legacy = hydrateWorkspaceDefaults(JSON.parse(text) as Workspace);
          await this.saveWorkspace(legacy);
          return legacy;
        }
      } catch (_) {}
      const fresh = initialWorkspace();
      await this.saveWorkspace(fresh);
      return fresh;
    }

    const ws = hydrateWorkspaceDefaults(JSON.parse(metaRaw) as Workspace);
    const chats: Conversation[] = [];
    const convMap = new Map<string, Conversation>();
    const convRs = await this.store!.querySql('SELECT id, title, updated, pinned, persona_id, meta_json FROM conversations ORDER BY pinned DESC, updated DESC');
    try {
      while (convRs.goToNextRow()) {
        const id = convRs.getString(0);
        const title = convRs.getString(1);
        const updated = convRs.getLong(2);
        const pinned = convRs.getLong(3) === 1;
        const personaId = convRs.getString(4);
        const metaStr = convRs.getString(5);
        let meta: ConversationMetaPayload = {};
        if (metaStr) {
          try {
            meta = JSON.parse(metaStr) as ConversationMetaPayload;
          } catch (_) {
            meta = {};
          }
        }
        const conv: Conversation = {
          id,
          title,
          updated,
          pinned,
          personaId,
          messages: [],
          ephemeral: meta.ephemeral,
          contextStartIndex: meta.contextStartIndex,
          memoryOrganizedThrough: meta.memoryOrganizedThrough,
          overrideProviderId: meta.overrideProviderId,
          overrideModel: meta.overrideModel,
          overridePrompt: meta.overridePrompt,
          enabledMcpIds: meta.enabledMcpIds,
          enabledSkillIds: meta.enabledSkillIds,
          workspaceId: meta.workspaceId,
          toolPermissionMode: meta.toolPermissionMode,
          draftText: meta.draftText,
          imageGenMode: meta.imageGenMode,
          suggestions: meta.suggestions
        };
        chats.push(conv);
        convMap.set(id, conv);
      }
    } finally {
      convRs.close();
    }

    const msgRs = await this.store!.querySql('SELECT conversation_id, payload_json FROM messages ORDER BY seq ASC');
    try {
      while (msgRs.goToNextRow()) {
        const convId = msgRs.getString(0);
        const payload = msgRs.getString(1);
        const target = convMap.get(convId);
        if (target && payload) {
          try {
            target.messages.push(JSON.parse(payload) as ChatMessage);
          } catch (_) {}
        }
      }
    } finally {
      msgRs.close();
    }

    this.savedConvMetaSig.clear();
    this.savedConvMsgsSig.clear();
    for (let i = 0; i < chats.length; i++) {
      const c = chats[i];
      const metaJson = this.buildConversationMetaJson(c);
      this.savedConvMetaSig.set(c.id, this.conversationMetaSignature(c, metaJson));
      const payloads: string[] = [];
      for (let j = 0; j < c.messages.length; j++) {
        payloads.push(JSON.stringify(c.messages[j]));
      }
      this.savedConvMsgsSig.set(c.id, payloads.join('\u0001'));
    }
    this.hasSyncedChats = true;
    ws.conversations = chats;
    return ws;
  }

  saveWorkspace(ws: Workspace): Promise<void> {
    const snapshotChats = ws.conversations.filter((c: Conversation): boolean => !c.ephemeral);
    const metaCopy: Workspace = {
      version: ws.version,
      providers: ws.providers,
      personas: ws.personas,
      conversations: [],
      search: ws.search,
      searchServices: ws.searchServices,
      activeSearchId: ws.activeSearchId,
      globalProxy: ws.globalProxy,
      mcpEndpoint: ws.mcpEndpoint,
      mcpServers: ws.mcpServers,
      davDirectory: ws.davDirectory,
      davPath: ws.davPath,
      davFilename: ws.davFilename,
      davUsername: ws.davUsername,
      davPasswordRef: ws.davPasswordRef,
      davUserAgent: ws.davUserAgent,
      s3Config: ws.s3Config,
      backupConfig: ws.backupConfig,
      activeProvider: ws.activeProvider,
      activeConversation: ws.activeConversation,
      generationParams: ws.generationParams,
      modelDefaults: ws.modelDefaults,
      tts: ws.tts,
      asr: ws.asr,
      memories: ws.memories,
      userProfile: ws.userProfile,
      memoryTraces: ws.memoryTraces,
      memorySettings: ws.memorySettings,
      worldBooks: ws.worldBooks,
      instructionCards: ws.instructionCards,
      activeInstructionIds: ws.activeInstructionIds,
      quickPhrases: ws.quickPhrases,
      skills: ws.skills,
      workspaces: ws.workspaces,
      envVars: ws.envVars,
      scheduledTasks: ws.scheduledTasks,
      browserBookmarks: ws.browserBookmarks,
      appearance: ws.appearance,
      systemSettings: ws.systemSettings,
      translationPrefs: ws.translationPrefs,
      mediaTopics: ws.mediaTopics,
      toolOverrides: ws.toolOverrides,
      snapshots: ws.snapshots,
      userName: ws.userName,
      favoriteModels: ws.favoriteModels
    };
    const metaJson = JSON.stringify(metaCopy);

    const task = this.queue.then(async () => {
      await this.open();
      const processedChats: Conversation[] = [];
      for (let i = 0; i < snapshotChats.length; i++) {
        processedChats.push(await this.offloadConversationAttachments(snapshotChats[i]));
      }
      const rdb = this.store!;
      rdb.beginTransaction();
      try {
        await this.putMeta('workspace_meta', metaJson);
        const nextMetaSig = new Map<string, string>();
        const nextMsgsSig = new Map<string, string>();
        if (!this.hasSyncedChats) {
          await rdb.executeSql('DELETE FROM messages');
          await rdb.executeSql('DELETE FROM conversations');
          await rdb.executeSql('DELETE FROM message_search_idx');
          if (this.searchFtsReady) {
            try { await rdb.executeSql('DELETE FROM message_search_fts'); } catch (_) {}
          }
          for (let i = 0; i < processedChats.length; i++) {
            const chat = processedChats[i];
            const convMetaJson = this.buildConversationMetaJson(chat);
            nextMetaSig.set(chat.id, this.conversationMetaSignature(chat, convMetaJson));
            await rdb.executeSql(
              'INSERT OR REPLACE INTO conversations (id, title, updated, pinned, persona_id, meta_json) VALUES (?, ?, ?, ?, ?, ?)',
              [chat.id, chat.title, chat.updated, chat.pinned ? 1 : 0, chat.personaId, convMetaJson]
            );
            const payloads: string[] = [];
            for (let j = 0; j < chat.messages.length; j++) {
              const msg = chat.messages[j];
              const payload = JSON.stringify(msg);
              payloads.push(payload);
              await rdb.executeSql(
                'INSERT OR REPLACE INTO messages (id, conversation_id, seq, role, text, model, payload_json, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
                [msg.id, chat.id, j, msg.role, msg.text, msg.model, payload, msg.createdAt || chat.updated]
              );
              await this.upsertSearchRow(rdb, chat, j, msg);
            }
            nextMsgsSig.set(chat.id, payloads.join('\u0001'));
          }
        } else {
          const liveIds = new Set<string>();
          for (let i = 0; i < processedChats.length; i++) {
            liveIds.add(processedChats[i].id);
          }
          const prevIds = Array.from(this.savedConvMetaSig.keys());
          for (let i = 0; i < prevIds.length; i++) {
            const oldId = prevIds[i];
            if (!liveIds.has(oldId)) {
              await rdb.executeSql('DELETE FROM messages WHERE conversation_id = ?', [oldId]);
              await rdb.executeSql('DELETE FROM conversations WHERE id = ?', [oldId]);
              await this.deleteSearchRowsForConv(rdb, oldId);
            }
          }
          for (let i = 0; i < processedChats.length; i++) {
            const chat = processedChats[i];
            const convMetaJson = this.buildConversationMetaJson(chat);
            const metaSig = this.conversationMetaSignature(chat, convMetaJson);
            nextMetaSig.set(chat.id, metaSig);
            const metaChanged = this.savedConvMetaSig.get(chat.id) !== metaSig;
            if (metaChanged) {
              await rdb.executeSql(
                'INSERT OR REPLACE INTO conversations (id, title, updated, pinned, persona_id, meta_json) VALUES (?, ?, ?, ?, ?, ?)',
                [chat.id, chat.title, chat.updated, chat.pinned ? 1 : 0, chat.personaId, convMetaJson]
              );
            }
            const payloads: string[] = [];
            for (let j = 0; j < chat.messages.length; j++) {
              payloads.push(JSON.stringify(chat.messages[j]));
            }
            const msgsSig = payloads.join('\u0001');
            nextMsgsSig.set(chat.id, msgsSig);
            const msgsChanged = this.savedConvMsgsSig.get(chat.id) !== msgsSig;
            if (msgsChanged) {
              await rdb.executeSql('DELETE FROM messages WHERE conversation_id = ?', [chat.id]);
              for (let j = 0; j < chat.messages.length; j++) {
                const msg = chat.messages[j];
                await rdb.executeSql(
                  'INSERT OR REPLACE INTO messages (id, conversation_id, seq, role, text, model, payload_json, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
                  [msg.id, chat.id, j, msg.role, msg.text, msg.model, payloads[j], msg.createdAt || chat.updated]
                );
              }
            }
            if (metaChanged || msgsChanged) {
              await this.deleteSearchRowsForConv(rdb, chat.id);
              for (let j = 0; j < chat.messages.length; j++) {
                await this.upsertSearchRow(rdb, chat, j, chat.messages[j]);
              }
            }
          }
        }
        rdb.commit();
        this.savedConvMetaSig = nextMetaSig;
        this.savedConvMsgsSig = nextMsgsSig;
        this.hasSyncedChats = true;
      } catch (e) {
        try { rdb.rollBack(); } catch (_) {}
        this.hasSyncedChats = false;
        this.savedConvMetaSig.clear();
        this.savedConvMsgsSig.clear();
        throw e as Error;
      }
    });
    this.queue = task.catch(() => {});
    return task;
  }

  async addRequestLog(entry: RequestLogEntry): Promise<void> {
    await this.open();
    await this.store!.executeSql(
      'INSERT OR REPLACE INTO request_logs (id, ts, provider, model, url, status, duration_ms, req_preview, resp_preview, error) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [entry.id, entry.ts, entry.provider, entry.model, entry.url, entry.status, entry.durationMs,
        entry.reqPreview.slice(0, 4000), entry.respPreview.slice(0, 4000), entry.error.slice(0, 1000)]
    );
    await this.store!.executeSql(
      'DELETE FROM request_logs WHERE id NOT IN (SELECT id FROM request_logs ORDER BY ts DESC LIMIT 120)'
    );
  }

  async listRequestLogs(limit: number = 80): Promise<RequestLogEntry[]> {
    await this.open();
    const rs = await this.store!.querySql(
      'SELECT id, ts, provider, model, url, status, duration_ms, req_preview, resp_preview, error FROM request_logs ORDER BY ts DESC LIMIT ?',
      [limit]
    );
    const rows: RequestLogEntry[] = [];
    try {
      while (rs.goToNextRow()) {
        rows.push({
          id: rs.getString(0),
          ts: rs.getLong(1),
          provider: rs.getString(2),
          model: rs.getString(3),
          url: rs.getString(4),
          status: rs.getLong(5),
          durationMs: rs.getLong(6),
          reqPreview: rs.getString(7),
          respPreview: rs.getString(8),
          error: rs.getString(9)
        });
      }
    } finally {
      rs.close();
    }
    return rows;
  }

  async clearRequestLogs(): Promise<void> {
    await this.open();
    await this.store!.executeSql('DELETE FROM request_logs');
  }

  async addContextLog(entry: ContextLogEntry): Promise<void> {
    await this.open();
    await this.store!.executeSql(
      'INSERT OR REPLACE INTO context_logs (id, ts, conversation_id, model, payload_json, token_estimate) VALUES (?, ?, ?, ?, ?, ?)',
      [entry.id, entry.ts, entry.conversationId, entry.model, entry.payloadJson.slice(0, 16000), entry.tokenEstimate]
    );
    await this.store!.executeSql(
      'DELETE FROM context_logs WHERE id NOT IN (SELECT id FROM context_logs ORDER BY ts DESC LIMIT 60)'
    );
  }

  async listContextLogs(limit: number = 40): Promise<ContextLogEntry[]> {
    await this.open();
    const rs = await this.store!.querySql(
      'SELECT id, ts, conversation_id, model, payload_json, token_estimate FROM context_logs ORDER BY ts DESC LIMIT ?',
      [limit]
    );
    const rows: ContextLogEntry[] = [];
    try {
      while (rs.goToNextRow()) {
        rows.push({
          id: rs.getString(0),
          ts: rs.getLong(1),
          conversationId: rs.getString(2),
          model: rs.getString(3),
          payloadJson: rs.getString(4),
          tokenEstimate: rs.getLong(5)
        });
      }
    } finally {
      rs.close();
    }
    return rows;
  }

  async clearContextLogs(): Promise<void> {
    await this.open();
    await this.store!.executeSql('DELETE FROM context_logs');
  }

  async recordUsage(day: string, model: string, personaId: string, promptTokens: number, completionTokens: number, cachedTokens: number): Promise<void> {
    return this.enqueue(async (): Promise<void> => {
      await this.open();
      const key = day + '::' + model + '::' + personaId;
      const rs = await this.store!.querySql(
        'SELECT prompt_tokens, completion_tokens, cached_tokens, msg_count FROM usage_stats WHERE id = ?',
        [key]
      );
      let p = promptTokens;
      let c = completionTokens;
      let ca = cachedTokens;
      let cnt = 1;
      try {
        if (rs.goToNextRow()) {
          p += rs.getLong(0);
          c += rs.getLong(1);
          ca += rs.getLong(2);
          cnt += rs.getLong(3);
        }
      } finally {
        rs.close();
      }
      await this.store!.executeSql(
        'INSERT OR REPLACE INTO usage_stats (id, day, model, persona_id, prompt_tokens, completion_tokens, cached_tokens, msg_count) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
        [key, day, model, personaId, p, c, ca, cnt]
      );
    });
  }

  async listUsageStats(): Promise<UsageStatRow[]> {
    await this.open();
    const rs = await this.store!.querySql(
      'SELECT id, day, model, persona_id, prompt_tokens, completion_tokens, cached_tokens, msg_count FROM usage_stats ORDER BY day DESC'
    );
    const rows: UsageStatRow[] = [];
    try {
      while (rs.goToNextRow()) {
        rows.push({
          id: rs.getString(0),
          day: rs.getString(1),
          model: rs.getString(2),
          personaId: rs.getString(3),
          promptTokens: rs.getLong(4),
          completionTokens: rs.getLong(5),
          cachedTokens: rs.getLong(6),
          msgCount: rs.getLong(7)
        });
      }
    } finally {
      rs.close();
    }
    return rows;
  }

  async recordUsageEvent(ev: UsageEventRow): Promise<void> {
    await this.open();
    await this.store!.executeSql(
      'INSERT OR REPLACE INTO usage_events ' +
      '(id, ts, day, conversation_id, message_id, assistant_id, provider_id, provider_name, model_id, purpose, ' +
      'request_count, prompt_tokens, completion_tokens, cached_tokens, cache_write_tokens, reasoning_tokens, ' +
      'total_tokens, duration_ms, first_token_ms, cost_usd, saved_usd, is_estimated_cost) ' +
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        ev.id, ev.ts, ev.day, ev.conversationId, ev.messageId, ev.assistantId,
        ev.providerId, ev.providerName, ev.modelId, ev.purpose, ev.requestCount,
        ev.promptTokens, ev.completionTokens, ev.cachedTokens, ev.cacheWriteTokens, ev.reasoningTokens,
        ev.totalTokens, ev.durationMs, ev.firstTokenMs, ev.costUsd, ev.savedUsd, ev.isEstimatedCost ? 1 : 0
      ]
    );
  }

  async listUsageEvents(limit: number = 1000): Promise<UsageEventRow[]> {
    await this.open();
    const rs = await this.store!.querySql(
      'SELECT id, ts, day, conversation_id, message_id, assistant_id, provider_id, provider_name, model_id, purpose, ' +
      'request_count, prompt_tokens, completion_tokens, cached_tokens, cache_write_tokens, reasoning_tokens, ' +
      'total_tokens, duration_ms, first_token_ms, cost_usd, saved_usd, is_estimated_cost ' +
      'FROM usage_events ORDER BY ts DESC LIMIT ?',
      [limit]
    );
    const out: UsageEventRow[] = [];
    try {
      while (rs.goToNextRow()) {
        out.push({
          id: rs.getString(0),
          ts: rs.getLong(1),
          day: rs.getString(2),
          conversationId: rs.getString(3),
          messageId: rs.getString(4),
          assistantId: rs.getString(5),
          providerId: rs.getString(6),
          providerName: rs.getString(7),
          modelId: rs.getString(8),
          purpose: (rs.getString(9) || 'chat') as UsagePurpose,
          requestCount: rs.getLong(10) || 1,
          promptTokens: rs.getLong(11),
          completionTokens: rs.getLong(12),
          cachedTokens: rs.getLong(13),
          cacheWriteTokens: rs.getLong(14),
          reasoningTokens: rs.getLong(15),
          totalTokens: rs.getLong(16),
          durationMs: rs.getLong(17),
          firstTokenMs: rs.getLong(18),
          costUsd: rs.getDouble(19),
          savedUsd: rs.getDouble(20),
          isEstimatedCost: rs.getLong(21) === 1
        });
      }
    } finally {
      rs.close();
    }
    return out;
  }

  async backfillUsageEventsIfNeeded(
    conversations: Conversation[],
    providers: Provider[],
    legacyRows: UsageStatRow[]
  ): Promise<void> {
    return this.enqueue(async (): Promise<void> => {
      await this.open();
      const flag = await this.getMeta('usage_ledger_backfilled_v138');
      if (flag === '1') return;
      const countRs = await this.store!.querySql('SELECT COUNT(*) FROM usage_events');
      let existingCount = 0;
      try {
        if (countRs.goToNextRow()) existingCount = countRs.getLong(0);
      } finally {
        countRs.close();
      }
      if (existingCount > 0) {
        await this.putMeta('usage_ledger_backfilled_v138', '1');
        return;
      }

      const provNames = new Map<string, string>();
      const provRates = new Map<string, number>();
      for (let i = 0; i < providers.length; i++) {
        provNames.set(providers[i].id, providers[i].name);
        if (typeof providers[i].priceRate === 'number' && providers[i].priceRate! > 0) {
          provRates.set(providers[i].id, providers[i].priceRate!);
        }
      }

      const padTwo = (n: number): string => (n < 10 ? `0${n}` : `${n}`);
      const dayFromTs = (ts: number): string => {
        const d = new Date(ts);
        return `${d.getFullYear()}-${padTwo(d.getMonth() + 1)}-${padTwo(d.getDate())}`;
      };

      const rdb = this.store!;
      rdb.beginTransaction();
      try {
        let insertedMessages = 0;
        for (let ci = 0; ci < conversations.length; ci++) {
          const conv = conversations[ci];
          for (let mi = 0; mi < conv.messages.length; mi++) {
            const msg = conv.messages[mi];
            if (msg.role !== 'assistant' || !msg.usage) continue;
            const ts = msg.createdAt && msg.createdAt > 0 ? msg.createdAt : (conv.updated || Date.now());
            const pId = msg.providerId || conv.overrideProviderId || '';
            const pName = provNames.get(pId) || (pId || '历史对话');
            const cost = estimateUsageCost(msg.model, msg.usage, provRates.get(pId));
            await this.recordUsageEvent({
              id: `bf_${msg.id}`,
              ts,
              day: dayFromTs(ts),
              conversationId: conv.id,
              messageId: msg.id,
              assistantId: conv.personaId || 'default',
              providerId: pId,
              providerName: pName,
              modelId: msg.model || '',
              purpose: 'chat',
              requestCount: msg.requestCount || 1,
              promptTokens: msg.usage.promptTokens || 0,
              completionTokens: msg.usage.completionTokens || 0,
              cachedTokens: msg.usage.cachedTokens || 0,
              cacheWriteTokens: msg.usage.cacheWriteTokens || 0,
              reasoningTokens: msg.usage.reasoningTokens || 0,
              totalTokens: msg.usage.totalTokens || ((msg.usage.promptTokens || 0) + (msg.usage.completionTokens || 0)),
              durationMs: msg.usage.durationMs || 0,
              firstTokenMs: msg.firstTokenMs || 0,
              costUsd: cost.costUsd,
              savedUsd: cost.savedUsd,
              isEstimatedCost: cost.isEstimatedCost
            });
            insertedMessages++;
          }
        }

        if (insertedMessages === 0 && legacyRows.length > 0) {
          for (let i = 0; i < legacyRows.length; i++) {
            const row = legacyRows[i];
            const parsedDay = new Date(row.day + 'T12:00:00');
            const ts = isNaN(parsedDay.getTime()) ? Date.now() : parsedDay.getTime();
            const u: TokenUsage = {
              promptTokens: row.promptTokens,
              completionTokens: row.completionTokens,
              cachedTokens: row.cachedTokens,
              totalTokens: row.promptTokens + row.completionTokens,
              durationMs: 0
            };
            const cost = estimateUsageCost(row.model, u);
            await this.recordUsageEvent({
              id: `bf_stat_${row.id}`,
              ts,
              day: row.day,
              conversationId: '',
              messageId: '',
              assistantId: row.personaId || 'default',
              providerId: '',
              providerName: '历史统计',
              modelId: row.model || '',
              purpose: 'chat',
              requestCount: Math.max(1, row.msgCount || 1),
              promptTokens: row.promptTokens,
              completionTokens: row.completionTokens,
              cachedTokens: row.cachedTokens,
              cacheWriteTokens: 0,
              reasoningTokens: 0,
              totalTokens: row.promptTokens + row.completionTokens,
              durationMs: 0,
              firstTokenMs: 0,
              costUsd: cost.costUsd,
              savedUsd: cost.savedUsd,
              isEstimatedCost: cost.isEstimatedCost
            });
          }
        }

        await this.putMeta('usage_ledger_backfilled_v138', '1');
        rdb.commit();
      } catch (e) {
        try { rdb.rollBack(); } catch (_) {}
        throw e as Error;
      }
    });
  }

  private async upsertSearchRow(
    rdb: relationalStore.RdbStore,
    chat: Conversation,
    seq: number,
    msg: ChatMessage
  ): Promise<void> {
    const cleanText = (msg.text || '').trim();
    if (!cleanText) return;
    const title = chat.title || '';
    const updated = msg.createdAt || chat.updated || Date.now();
    await rdb.executeSql(
      'INSERT OR REPLACE INTO message_search_idx (msg_id, conv_id, seq, role, conv_title, content, updated) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [msg.id, chat.id, seq, msg.role, title, cleanText, updated]
    );
    if (this.searchFtsReady) {
      try {
        await rdb.executeSql(
          'INSERT INTO message_search_fts (msg_id, conv_id, seq, role, conv_title, content) VALUES (?, ?, ?, ?, ?, ?)',
          [msg.id, chat.id, String(seq), msg.role, title, cleanText]
        );
      } catch (_) {}
    }
  }

  private async deleteSearchRowsForConv(rdb: relationalStore.RdbStore, convId: string): Promise<void> {
    await rdb.executeSql('DELETE FROM message_search_idx WHERE conv_id = ?', [convId]);
    if (this.searchFtsReady) {
      try { await rdb.executeSql('DELETE FROM message_search_fts WHERE conv_id = ?', [convId]); } catch (_) {}
    }
  }

  private async ensureSearchIndexPopulated(): Promise<void> {
    return this.enqueue(async (): Promise<void> => {
      await this.open();
      const flag = await this.getMeta('msg_search_indexed_v138');
      if (flag === '1') return;
      const rdb = this.store!;
      rdb.beginTransaction();
      try {
        await rdb.executeSql('DELETE FROM message_search_idx');
        if (this.searchFtsReady) {
          try { await rdb.executeSql('DELETE FROM message_search_fts'); } catch (_) {}
        }
        const rs = await rdb.querySql(
          'SELECT m.id, m.conversation_id, m.seq, m.role, c.title, m.text, m.created_at ' +
          'FROM messages m LEFT JOIN conversations c ON m.conversation_id = c.id'
        );
        try {
          while (rs.goToNextRow()) {
            const msgId = rs.getString(0);
            const convId = rs.getString(1);
            const seq = rs.getLong(2);
            const role = rs.getString(3);
            const title = rs.getString(4) || '';
            const text = (rs.getString(5) || '').trim();
            const ts = rs.getLong(6);
            if (!text) continue;
            await rdb.executeSql(
              'INSERT OR REPLACE INTO message_search_idx (msg_id, conv_id, seq, role, conv_title, content, updated) VALUES (?, ?, ?, ?, ?, ?, ?)',
              [msgId, convId, seq, role, title, text, ts]
            );
            if (this.searchFtsReady) {
              try {
                await rdb.executeSql(
                  'INSERT INTO message_search_fts (msg_id, conv_id, seq, role, conv_title, content) VALUES (?, ?, ?, ?, ?, ?)',
                  [msgId, convId, String(seq), role, title, text]
                );
              } catch (_) {}
            }
          }
        } finally {
          rs.close();
        }
        await this.putMeta('msg_search_indexed_v138', '1');
        rdb.commit();
      } catch (e) {
        try { rdb.rollBack(); } catch (_) {}
        throw e as Error;
      }
    });
  }

  private sliceSnippet(text: string, queryLower: string): [string, string, string] {
    const compact = text.replace(/\s+/g, ' ').trim();
    const idx = compact.toLowerCase().indexOf(queryLower);
    if (idx < 0) {
      return [compact.slice(0, 72), '', ''];
    }
    const start = Math.max(0, idx - 26);
    const end = Math.min(compact.length, idx + queryLower.length + 46);
    const before = (start > 0 ? '…' : '') + compact.slice(start, idx);
    const matched = compact.slice(idx, idx + queryLower.length);
    const after = compact.slice(idx + queryLower.length, end) + (end < compact.length ? '…' : '');
    return [before, matched, after];
  }

  async searchConversationsIndexed(
    query: string,
    scope: ConversationSearchScope = 'all',
    limit: number = 60
  ): Promise<ConversationSearchHit[]> {
    const clean = (query || '').trim();
    if (clean.length === 0) return [];
    await this.ensureSearchIndexPopulated();
    const qLower = clean.toLowerCase();
    const escapedLike = qLower.replace(/\\/g, '\\\\').replace(/%/g, '\\%').replace(/_/g, '\\_');
    const likeArg = '%' + escapedLike + '%';
    const hits: ConversationSearchHit[] = [];

    if (scope === 'all' || scope === 'title') {
      const titleRs = await this.store!.querySql(
        'SELECT id, title, updated FROM conversations WHERE LOWER(title) LIKE ? ESCAPE \'\\\' ORDER BY updated DESC LIMIT ?',
        [likeArg, limit]
      );
      try {
        while (titleRs.goToNextRow()) {
          const title = titleRs.getString(1) || '';
          const parts = this.sliceSnippet(title, qLower);
          hits.push({
            convId: titleRs.getString(0),
            convTitle: title,
            msgId: 'title_' + titleRs.getString(0),
            msgIndex: 0,
            role: 'title',
            snippetBefore: parts[0],
            snippetMatch: parts[1],
            snippetAfter: parts[2],
            updated: titleRs.getLong(2)
          });
        }
      } finally {
        titleRs.close();
      }
      if (scope === 'title') return hits.slice(0, limit);
    }

    const roleClause = (scope === 'user' || scope === 'assistant') ? ' AND role = ?' : '';
    const args: relationalStore.ValueType[] = [likeArg];
    if (roleClause) args.push(scope);
    args.push(limit);

    // Query FTS4 for multi-char ASCII token hints first if available, merged/supplemented by indexed substring lookup
    const seenMsg = new Set<string>();
    if (this.searchFtsReady && /^[A-Za-z0-9_ ]{2,}$/.test(clean)) {
      try {
        const ftsToken = clean.split(/\s+/).filter((w: string): boolean => w.length > 0).map((w: string): string => w + '*').join(' ');
        if (ftsToken) {
          const ftsSql = `SELECT f.conv_id, f.conv_title, f.msg_id, f.seq, f.role, f.content, COALESCE(c.updated, 0) ` +
            `FROM message_search_fts f LEFT JOIN conversations c ON f.conv_id = c.id ` +
            `WHERE message_search_fts MATCH ?` + (scope === 'user' || scope === 'assistant' ? ' AND f.role = ?' : '') + ` LIMIT ?`;
          const ftsArgs: relationalStore.ValueType[] = [ftsToken];
          if (scope === 'user' || scope === 'assistant') ftsArgs.push(scope);
          ftsArgs.push(limit);
          const ftsRs = await this.store!.querySql(ftsSql, ftsArgs);
          try {
            while (ftsRs.goToNextRow()) {
              const mId: string = ftsRs.getString(2);
              const content: string = ftsRs.getString(5) || '';
              if (!content.toLowerCase().includes(qLower) || seenMsg.has(mId)) continue;
              seenMsg.add(mId);
              const parts = this.sliceSnippet(content, qLower);
              hits.push({
                convId: ftsRs.getString(0),
                convTitle: ftsRs.getString(1) || '未命名对话',
                msgId: mId,
                msgIndex: Number(ftsRs.getString(3)) || 0,
                role: (ftsRs.getString(4) === 'user' ? 'user' : 'assistant'),
                snippetBefore: parts[0],
                snippetMatch: parts[1],
                snippetAfter: parts[2],
                updated: ftsRs.getLong(6)
              });
            }
          } finally {
            ftsRs.close();
          }
        }
      } catch (_) {}
    }

    if (hits.length < limit) {
      const idxRs = await this.store!.querySql(
        'SELECT conv_id, conv_title, msg_id, seq, role, content, updated FROM message_search_idx ' +
        'WHERE LOWER(content) LIKE ? ESCAPE \'\\\'' + roleClause + ' ORDER BY updated DESC LIMIT ?',
        args
      );
      try {
        while (idxRs.goToNextRow() && hits.length < limit) {
          const mId: string = idxRs.getString(2);
          if (seenMsg.has(mId)) continue;
          seenMsg.add(mId);
          const content: string = idxRs.getString(5) || '';
          const parts = this.sliceSnippet(content, qLower);
          hits.push({
            convId: idxRs.getString(0),
            convTitle: idxRs.getString(1) || '未命名对话',
            msgId: mId,
            msgIndex: idxRs.getLong(3),
            role: (idxRs.getString(4) === 'user' ? 'user' : 'assistant'),
            snippetBefore: parts[0],
            snippetMatch: parts[1],
            snippetAfter: parts[2],
            updated: idxRs.getLong(6)
          });
        }
      } finally {
        idxRs.close();
      }
    }

    return hits.slice(0, limit);
  }

  async saveMediaBatch(batch: MediaBatchRecord): Promise<void> {
    await this.open();
    await this.store!.executeSql(
      'INSERT OR REPLACE INTO media_batches (id, topic_id, mode, status, created_at, updated_at, payload_json) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [batch.id, batch.topicId, batch.mode, batch.status, batch.createdAt, batch.updatedAt, JSON.stringify(batch)]
    );
  }

  async listMediaBatches(topicId?: string, limit: number = 120): Promise<MediaBatchRecord[]> {
    await this.open();
    const args: relationalStore.ValueType[] = topicId && topicId.trim() ? [topicId.trim(), limit] : [limit];
    const sql = topicId && topicId.trim()
      ? 'SELECT payload_json FROM media_batches WHERE topic_id = ? ORDER BY created_at DESC LIMIT ?'
      : 'SELECT payload_json FROM media_batches ORDER BY created_at DESC LIMIT ?';
    const rs = await this.store!.querySql(sql, args);
    const out: MediaBatchRecord[] = [];
    try {
      while (rs.goToNextRow()) {
        const raw = rs.getString(0);
        if (!raw) continue;
        try {
          out.push(JSON.parse(raw) as MediaBatchRecord);
        } catch (_) {}
      }
    } finally {
      rs.close();
    }
    return out;
  }

  async deleteMediaBatch(id: string): Promise<void> {
    await this.open();
    await this.store!.executeSql('DELETE FROM media_batches WHERE id = ?', [id]);
  }

  async deleteMediaBatchesByTopic(topicId: string): Promise<void> {
    await this.open();
    await this.store!.executeSql('DELETE FROM media_batches WHERE topic_id = ?', [topicId]);
  }
}
